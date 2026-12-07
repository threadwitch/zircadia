ARG BASE_IMAGE="${BASE_IMAGE:-}"
FROM scratch AS ctx

COPY build_files /build
COPY system_files /files
COPY cosign.pub /files/usr/share/pki/containers/zircadia.pub
# Universal Blue is also Zirconium's bootstrap source. Review the signed
# artifact and its embedded Homebrew commit together when changing this pin.
COPY --from=ghcr.io/ublue-os/brew@sha256:24e334c634da33caac0b4e740780477195a1ef23651810edd89e3da3a519cd75 /system_files/usr/share/homebrew.tar.zst /brew-bootstrap/homebrew.tar.zst

FROM "${BASE_IMAGE}"

# Verify inherited Fedora CA remediation (or the F44-only fallback) before network installs.
RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    --mount=type=tmpfs,dst=/var \
    --mount=type=tmpfs,dst=/tmp \
    --mount=type=tmpfs,dst=/run \
    --mount=type=tmpfs,dst=/boot \
    /ctx/build/00-ca-certificates.sh

RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    --mount=type=tmpfs,dst=/var \
    --mount=type=tmpfs,dst=/tmp \
    --mount=type=tmpfs,dst=/run \
    --mount=type=tmpfs,dst=/boot \
    --mount=type=cache,dst=/var/cache/libdnf5 \
    /ctx/build/01-source-fetch.sh

RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    --mount=type=tmpfs,dst=/var \
    --mount=type=tmpfs,dst=/tmp \
    --mount=type=tmpfs,dst=/run \
    --mount=type=tmpfs,dst=/boot \
    --mount=type=cache,dst=/var/cache/libdnf5 \
    /ctx/build/02-driver-install.sh

RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    --mount=type=tmpfs,dst=/var \
    --mount=type=tmpfs,dst=/tmp \
    --mount=type=tmpfs,dst=/run \
    --mount=type=tmpfs,dst=/boot \
    --mount=type=cache,dst=/var/cache/libdnf5 \
    /ctx/build/03-gaming-install.sh

# 1Password is no longer included. Keep 04-1p-install.sh for reference, but
# do not run its package install or dedicated browser/sysusers/tmpfiles setup.

RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    --mount=type=tmpfs,dst=/var \
    --mount=type=tmpfs,dst=/tmp \
    --mount=type=tmpfs,dst=/run \
    --mount=type=tmpfs,dst=/boot \
    --mount=type=cache,dst=/var/cache/libdnf5 \
    /ctx/build/05-util-install.sh

RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    --network=none \
    /ctx/build/06-brew-bootstrap.sh /ctx/brew-bootstrap/homebrew.tar.zst /usr/share/homebrew.tar.zst

RUN --mount=type=bind,from=ctx,source=/,target=/ctx \
    --mount=type=tmpfs,dst=/run \
    --mount=type=tmpfs,dst=/boot \
    --network=none \
    /ctx/build/99-final-hooks.sh

RUN rm -rf /var/* && mkdir /var/tmp && bootc container lint
