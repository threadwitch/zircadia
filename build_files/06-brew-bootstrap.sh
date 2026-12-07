#!/usr/bin/env bash

set -euo pipefail

source_archive="${1:?expected source Homebrew bootstrap archive}"
target_archive="${2:?expected inherited Homebrew bootstrap archive}"

# Homebrew/brew tag 7.0.19. Don't accept an older active checkout merely
# because the newer ref exists somewhere in the Git repository.
brew_commit="b8443ca5951c6e793802490f83ebfab3c45aa338"
brew_git="home/linuxbrew/.linuxbrew/Homebrew/.git"
if ! head_ref="$(tar --zstd -xOf "${source_archive}" "${brew_git}/HEAD")" ||
   ! stable_commit="$(tar --zstd -xOf "${source_archive}" "${brew_git}/refs/heads/stable")" ||
   [[ "${head_ref}" != "ref: refs/heads/stable" || "${stable_commit}" != "${brew_commit}" ]]; then
    echo "Expected Homebrew 7.0.19 as the active bootstrap checkout." >&2
    exit 1
fi

if [[ ! -f "${target_archive}" || -L "${target_archive}" ]]; then
    echo "Missing inherited regular Homebrew bootstrap archive: ${target_archive}" >&2
    exit 1
fi

# Preserve Zirconium's archive attributes (including component metadata).
# Replace the archive without editing an existing inode that may be shared.
staged="$(mktemp "${target_archive}.XXXXXX")"
trap 'rm -f -- "${staged}"' EXIT
cat -- "${source_archive}" > "${staged}"
cp --attributes-only --preserve=mode,ownership,xattr -- "${target_archive}" "${staged}"
mv -T -- "${staged}" "${target_archive}"
