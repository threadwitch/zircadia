# Niri 26.04 Fedora 45 backport candidate

This is a staging-only recipe. It neither builds nor installs an RPM as part of
the image workflow. Do not switch to a nightly or enable another package repo
for this change.

- Base binary: `niri-26.04-1.fc45.x86_64`, from the yalter/niri Copr.
- [Original build 10388858 (including SRPM and spec)](https://download.copr.fedorainfracloud.org/results/yalter/niri/fedora-45-x86_64/10388858-niri/).
- [Copr key](https://download.copr.fedorainfracloud.org/results/yalter/niri/pubkey.gpg):
  fingerprint `87053F2EA1AEF5E0F6804E6DFF6D94F4EBCA512F`.
- [Upstream fix (one Rust source file)](https://github.com/YaLTeR/niri/commit/c80120646e212c90d9caffa246cdf085a5c7e9de).
  It keeps a pending lock when the output cannot render and permits replacement
  if the pending client is gone. It does not change dependencies or session
  resources.
- Upstream patch SHA-256:
  `62eb4fd5c681d52335319d9e69579833a0a5c14243f8c02fd4dff22efb58e681`.
- Copr-published unmodified spec SHA-256:
  `a68151d52f98e0ef4eee83d993decd5a33b734fba0fdd4af1c7d32c86b2a01bf`.
- Candidate release: `niri-26.04-1.fc45.zircadia.1.x86_64`. A newer distro
  release may supersede it without containing the fix. Verify source inclusion,
  never infer it from RPM ordering.

## Offline source preparation

Prefer the verified Copr SRPM as a source of inputs where available. There is
also a public-source route using exactly the URLs declared by the published
spec, with these three files in one input directory:

- `niri.spec`, from Copr build 10388858, linked above.
- [`v26.04.tar.gz`](https://github.com/YaLTeR/niri/archive/refs/tags/v26.04.tar.gz),
  SHA-256 `134c602d8e0d53413a52d6cd58f9ce7e79a07d03288ee0a51ba1abd5db1b1ad9`.
- [`niri-26.04-vendored-dependencies.tar.xz`](https://github.com/YaLTeR/niri/releases/download/v26.04/niri-26.04-vendored-dependencies.tar.xz),
  SHA-256 `407c525cd78710e72455c48741756857ca47dc32910a42f82cd40992a34beed6`,
  matching the [GitHub release API digest](https://api.github.com/repos/YaLTeR/niri/releases/tags/v26.04).

Run `./prepare.sh INPUT_DIR NEW_RPM_TOPDIR` to verify inputs and prepare the
patched spec and sources offline, without invoking an RPM build. Both archives
were downloaded independently of the Copr SRPM, and the fix was checked against
the v26.04 source. This route is not proof of byte identity with the contents
of the original signed Copr SRPM; retain that provenance distinction.

## Build gates

1. Prefer obtaining the exact F45 Copr SRPM. Inspect the public key fingerprint, import
   the key into an isolated RPM key database, and verify that the RPM signature
   (not only its internal digests) is valid under that key. Record the SRPM
   SHA-256. The SRPM download redirects to a host blocked in this staging
   environment, so its signature and contents are not yet verified.
2. In a Fedora 45 build environment, extract the SRPM into disposable storage
   with the verified spec in the RPM specs directory and source archives in
   the sources directory. Confirm the extracted spec has the pinned spec hash
   above. Stop on drift; do not substitute another provider's spec or use an
   arbitrary source or vendor archive. An independently sourced candidate may
   instead use the pinned preparation method above, with no claim of byte
   identity with the original signed SRPM.
3. If not already prepared by the script, from the extracted spec directory, apply `patch -F0 -p1 <
   /path/to/niri.spec.diff`. Copy the verified `c8012064.patch` into the RPM
   sources directory. Existing `%autosetup -p1 -a1` applies Patch0 and unpacks
   the Copr SRPM's vendored sources. Produce a new SRPM and rebuild it in a
   clean Fedora 45 x86_64 mock chroot. Retain exact build dependencies in the
   build log; the spec declares cargo-rpm-macros >= 25, Clang, Mesa EGL and
   Wayland/seat/input/display/audio/text/graphics development dependencies.
   Keep existing Cargo vendoring and `%check` enabled; do not resolve new
   dependencies or fetch Cargo sources during build.
4. Before image integration, verify the RPM NEVRA, SHA-256, signature under the
   project's approved release key, and diff RPM file lists, runtime requirements,
   scriptlets and service/portal files against the inherited RPM. Test a scratch
   image for a normal Niri session, portal activation and ordinary lock/unlock.
   Use an exact, verified image input and keep the previous image available
   for rollback; do not add a floating dependency or switch Copr providers.
5. Retire only after the actual replacement image includes a verified fixed
   package. No build, signing, image change or runtime test has been performed.

The optional `check-niri-backport.yml` workflow is a build check only. It
runs on scoped PRs (or manual dispatch), uses a digest-pinned Fedora 45
container, runs the inherited package checks, and logs package metadata.
It does not sign, upload, deploy or install the candidate. Fedora package
repositories supply build dependencies at execution time; the logged NEVRAs
are not a pre-pinned dependency set. A green check is not a runtime test.
