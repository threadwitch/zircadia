#!/usr/bin/env bash

set -xeou pipefail

# Compare exact installed RPMs using RPM's EVR rules, not string comparison.
rpm_evr() {
	rpm -q --qf '%{EPOCHNUM}:%{VERSION}-%{RELEASE}\n' "$1"
}

evr_at_least() {
	local comparison
	[[ "$1" =~ ^[0-9]+:[[:alnum:].+~^_]+-[[:alnum:].+~^_]+$ ]] || return 1
	comparison="$(INSTALLED_EVR="$1" MINIMUM_EVR="$2" \
		rpm --eval '%{lua:print(rpm.ver(os.getenv("INSTALLED_EVR")) >= rpm.ver(os.getenv("MINIMUM_EVR")))}')" || return 1
	[[ "${comparison}" == true ]]
}

# Temporary, Fedora 45 x86_64 only. CVE-2026-133842 and CVE-2026-133845
# are fixed together in upstream Flatpak 1.18.6. Fedora's version includes
# "^really" to describe the upstream version actually packaged.
# https://bodhi.fedoraproject.org/updates/FEDORA-2026-967a114b7a
if [[ "$(rpm --eval '%{fedora}')" == 45 ]]; then
	flatpak_version='1.19.0^really1.18.6'
	flatpak_release='1.fc45'
	flatpak_minimum="0:${flatpak_version}-${flatpak_release}"
	flatpak_packages=(flatpak.x86_64 flatpak-selinux.noarch flatpak-session-helper.x86_64)

	flatpak_is_fixed() {
		local expected evr package
		expected="$(rpm_evr flatpak.x86_64)" || return 1
		evr_at_least "${expected}" "${flatpak_minimum}" || return 1
		for package in "${flatpak_packages[@]}"; do
			[[ "$(rpm -q --qf '%{VENDOR}' "${package}")" == 'Fedora Project' ]] || return 1
			evr="$(rpm_evr "${package}")" || return 1
			[[ "${evr}" == "${expected}" ]] || return 1
		done
	}

	if ! flatpak_is_fixed; then
		# Take an official stable fix if it has reached the Fedora repositories.
		dnf -y --refresh --disablerepo='*' --enablerepo=fedora --enablerepo=updates \
			--setopt=fedora.pkg_gpgcheck=1 --setopt=updates.pkg_gpgcheck=1 \
			--setopt=install_weak_deps=False upgrade "${flatpak_packages[@]}"
	fi

	if ! flatpak_is_fixed; then
		# Never enable updates-testing. Use only the three signed Koji RPMs,
		# with SHA-256 verified against Fedora's published package metadata.
		# No repo dependencies, imported keys, downgrades or scriptlet bypass.
		flatpak_sha256=(
			'6a339ce9f5876c6baa3106b7d2617df2c3747ac11e91d31c9b55b209cf4614bb'
			'a29e479a1181292ec259fced5346413769aac2e37c97fc2d653a8752383d6e60'
			'a83e9c4afaa5e2c0235149cbe665485529575280caa744d78d4692be92c4fa3c'
		)
		flatpak_koji="https://kojipkgs.fedoraproject.org/packages/flatpak/${flatpak_version}/${flatpak_release}/data/signed/f577861e"
		flatpak_dir="$(mktemp -d)"
		trap 'rm -rf "${flatpak_dir}"' EXIT
		flatpak_rpms=()
		for i in "${!flatpak_packages[@]}"; do
			package="${flatpak_packages[i]}"
			package_name="${package%.*}"
			package_arch="${package##*.}"
			package_file="${package_name}-${flatpak_version}-${flatpak_release}.${package_arch}.rpm"
			package_path="${flatpak_dir}/${package_file}"
			curl --fail --show-error --location --retry 3 --proto '=https' --proto-redir '=https' \
				"${flatpak_koji}/${package_arch}/${package_file}" --output "${package_path}"
			printf '%s  %s\n' "${flatpak_sha256[i]}" "${package_path}" | sha256sum --check --strict
			rpmkeys --define '_pkgverify_level all' --checksig --verbose "${package_path}"
			flatpak_rpms+=("${package_path}")
		done
		dnf -y --disablerepo='*' --setopt=localpkg_gpgcheck=1 \
			--setopt=install_weak_deps=False upgrade "${flatpak_rpms[@]}"
		rm -rf "${flatpak_dir}"
		trap - EXIT
	fi
	if ! flatpak_is_fixed; then
		echo "Expected aligned Fedora Flatpak packages >= ${flatpak_minimum}." >&2
		exit 1
	fi
fi

dnf -y --enablerepo=terra install \
	yazi \
	7zip \
	poppler \
	fd-find \
	ripgrep \
	fzf \
	zoxide \
	ImageMagick

# Keep the existing Terra package and its sandbox integration. This floor is
# an update from the last image, not a claim of parity with upstream Chromium.
dnf -y --enablerepo=terra install --from-repo=terra helium-browser-bin.x86_64
if ! evr_at_least "$(rpm_evr helium-browser-bin.x86_64)" '0:0.22.1.1-0'; then
	echo "Expected Terra helium-browser-bin >= 0.22.1.1." >&2
	exit 1
fi

# Apparently this should help with printing issues?
dnf -y install system-config-printer system-config-printer-applet

# Use iwd as the NetworkManager WiFi backend. It handles Intel AX2xx/AX3xx
# and mixed WPA2/WPA3 networks more reliably than wpa_supplicant on some
# consumer routers (e.g., ThinkPad X1 Carbon Gen 11).
dnf -y install iwd

# YubiKey Stuff
dnf -y install \
	pam-u2f \
	pam_yubico \
	pamu2fcfg \
	yubikey-manager

# Smartcard / PC-SC: age-plugin-yubikey and GnuPG's scdaemon need direct PC/SC
# access to the YubiKey CCID interface. opensc's PKCS#11/CCID integration grabs
# that interface and prevents pcscd from serving the card
# (https://bugzilla.redhat.com/show_bug.cgi?id=1893131). Remove opensc and enable
# the pcscd activation socket so PC/SC works out of the box. pcscd.service is
# socket-activated (no WantedBy of its own), so enable pcscd.socket, not the
# service.
if rpm -q opensc >/dev/null 2>&1; then
	dnf -y remove opensc
fi
systemctl enable pcscd.socket

# Bootstrap tools available from Fedora. Keep age from Fedora.
dnf -y install age

# Nushell from Gemfury: Fedora/Terra lag upstream (Fedora ships 0.99.x; upstream
# is 0.114.x). Gemfury tracks upstream. Pin to the latest version for a
# deliberate, reproducible install rather than accepting a moving target.
# NOTE: Gemfury RPMs are unsigned, so gpgcheck=0 is required (see repo file).
# renovate: datasource=github-releases depName=nushell/nushell
nushell_version="0.116.1"
cat > /etc/yum.repos.d/fury-nushell.repo <<'EOF'
[gemfury-nushell]
name=Gemfury Nushell Repo
baseurl=https://yum.fury.io/nushell/
enabled=1
gpgcheck=0
gpgkey=https://yum.fury.io/nushell/gpg.key
EOF
# The Gemfury RPM %post runs `mkdir -p "$HOME/.config"`. On this bootc image
# $HOME=/root is a symlink to /var/roothome, which already exists, so mkdir
# errors and dnf5 escalates the non-critical scriptlet failure into a
# transaction failure (same class as 1Password, commit 7fcfa77). The scriptlet
# only runs post-install.nu to register plugins into the user's config dir,
# which is live-state that belongs to the running system, not the image.
# Install with scriptlets disabled; plugins register on first login.
dnf -y install --setopt=tsflags=noscripts "nushell-${nushell_version}"

# age-plugin-yubikey is not packaged for Fedora 44. Build the pinned crate
# against Fedora's system pcsc-lite, then remove the toolchain; unlike the
# Homebrew bottle, this resolves /run/pcscd/pcscd.comm without an environment
# override.
dnf -y install cargo pcsc-lite-devel
# renovate: datasource=crate depName=age-plugin-yubikey
age_plugin_yubikey_version="0.5.1"
export CARGO_HOME=/tmp/cargo-home
cargo install \
	--locked \
	--root /tmp/age-plugin-yubikey \
	--version "${age_plugin_yubikey_version}" \
	age-plugin-yubikey
install -m 0755 \
	/tmp/age-plugin-yubikey/bin/age-plugin-yubikey \
	/usr/bin/age-plugin-yubikey
dnf -y remove cargo pcsc-lite-devel
rm -rf /tmp/age-plugin-yubikey "${CARGO_HOME}"

# age-plugin-tpm is not packaged for Fedora 44. Its upstream release is a
# statically linked binary, so install the pinned, checksummed release artifact
# without adding a runtime dependency or leaving a Go toolchain in the image.
# renovate: datasource=github-releases depName=Foxboron/age-plugin-tpm
age_plugin_tpm_version="1.0.1"
age_plugin_tpm_url="https://github.com/Foxboron/age-plugin-tpm/releases/download/v${age_plugin_tpm_version}/age-plugin-tpm-v${age_plugin_tpm_version}-linux-amd64.tar.gz"
age_plugin_tpm_sha256="ba5930cef12998e1bf5e979bcbb45e4e4cefdac773144b57f7e9e391c8c7e3fe"
curl -fsSL "${age_plugin_tpm_url}" -o /tmp/age-plugin-tpm.tar.gz
printf '%s  %s\n' "${age_plugin_tpm_sha256}" /tmp/age-plugin-tpm.tar.gz | sha256sum --check --strict
tar -xzf /tmp/age-plugin-tpm.tar.gz -C /tmp
install -m 0755 /tmp/age-plugin-tpm/age-plugin-tpm /usr/bin/age-plugin-tpm
rm -rf /tmp/age-plugin-tpm /tmp/age-plugin-tpm.tar.gz

# sops and jj are not packaged for Fedora 44. Install pinned upstream release
# artifacts only after checking their published SHA-256 digests.
# renovate: datasource=github-releases depName=getsops/sops
sops_version="3.13.3"
sops_url="https://github.com/getsops/sops/releases/download/v${sops_version}/sops-${sops_version}-1.x86_64.rpm"
sops_sha256="f362eabc5b17b84894952fc57737eccf26ef8a4321453c165f4b1205b5544123"
curl -fsSL "${sops_url}" -o /tmp/sops.rpm
printf '%s  %s\n' "${sops_sha256}" /tmp/sops.rpm | sha256sum --check --strict
dnf -y install /tmp/sops.rpm
rm -f /tmp/sops.rpm

# COPR can retire pinned RPMs. Use the official static release instead, with
# its GitHub release-asset SHA-256 pinned alongside the full release tag.
# Renovate tracks the tag and archive checksum together.
# renovate: datasource=github-release-attachments depName=jj-vcs/jj
jj_version="v0.46.0"
jj_url="https://github.com/jj-vcs/jj/releases/download/${jj_version}/jj-${jj_version}-x86_64-unknown-linux-musl.tar.gz"
jj_sha256="fce0271158e665ceb82dc66c5eb95b1728649094e9133074f3b5baece345fc08"
jj_dir="$(mktemp -d)"
trap 'rm -rf "${jj_dir}"' EXIT
curl -fsSL "${jj_url}" -o "${jj_dir}/jj.tar.gz"
printf '%s  %s\n' "${jj_sha256}" "${jj_dir}/jj.tar.gz" | sha256sum --check --strict
tar -xzf "${jj_dir}/jj.tar.gz" -C "${jj_dir}" ./jj ./LICENSE
install -m 0755 "${jj_dir}/jj" /usr/bin/jj
install -Dm 0644 "${jj_dir}/LICENSE" /usr/share/licenses/jj/LICENSE
jj --version
rm -rf "${jj_dir}"
trap - EXIT

# Fonts good.
dnf -y install \
	google-noto-fonts-all \
	google-noto-emoji-fonts \
	artwiz-aleczapka-fonts \
	atkinson-hyperlegible-next-fonts \
	atkinson-hyperlegible-mono-fonts \
	catharsis-cormorant-fonts-all \
	fontawesome-fonts-all \
	google-roboto-fonts \
	google-roboto-condensed-fonts \
	google-roboto-mono-fonts \
	google-roboto-slab-fonts \
	vernnobile-oswald-fonts

# Moar fonts
dnf -y --enablerepo=terra install \
	0xproto-nerd-fonts \
	ia-writer-nerd-fonts \
	inconsolata-nerd-fonts \
	iosevka-nerd-fonts \
	spacemono-nerd-fonts \
	opendyslexic-nerd-fonts

# I don't want this
dnf -y remove \
	valent \
	firefox \
	firefox-langpacks \
	fedora-chromium-config

# Keep the inherited Tailscale package; don't replace it with the older
# Fedora stable stream. 1.104.4 is the floor for the October SSH/Serve fixes.
if [[ "$(rpm --eval '%{fedora}')" == 45 ]]; then
	if ! evr_at_least "$(rpm_evr tailscale.x86_64)" '0:1.104.4-0'; then
		echo "Expected inherited Tailscale >= 1.104.4." >&2
		exit 1
	fi
	if ! flatpak_is_fixed; then
		echo "Final Flatpak package family fell below the remediation floor or is misaligned." >&2
		exit 1
	fi
fi
