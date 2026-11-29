#!/usr/bin/env bash
# Prepare files for rpmbuild -bs without networking or invoking the build.
set -euo pipefail

if [[ $# != 2 ]]; then
    printf 'Usage: %s INPUT_DIR NEW_RPM_TOPDIR\n' "$0" >&2
    exit 2
fi

recipe=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
input=$(cd -- "$1" && pwd)
topdir=$2
(
    cd -- "$input"
    sha256sum --check --strict <<'SUMS'
a68151d52f98e0ef4eee83d993decd5a33b734fba0fdd4af1c7d32c86b2a01bf  niri.spec
134c602d8e0d53413a52d6cd58f9ce7e79a07d03288ee0a51ba1abd5db1b1ad9  v26.04.tar.gz
407c525cd78710e72455c48741756857ca47dc32910a42f82cd40992a34beed6  niri-26.04-vendored-dependencies.tar.xz
SUMS
)
(
    cd -- "$recipe"
    printf '%s  %s\n' 62eb4fd5c681d52335319d9e69579833a0a5c14243f8c02fd4dff22efb58e681 c8012064.patch |
       sha256sum --check --strict
)
# Refuse to reuse a build tree.
mkdir -- "$topdir"
mkdir -- "$topdir/SOURCES" "$topdir/SPECS"
cp -- "$input/v26.04.tar.gz" "$input/niri-26.04-vendored-dependencies.tar.xz" "$recipe/c8012064.patch" "$topdir/SOURCES/"
cp -- "$input/niri.spec" "$topdir/SPECS/"
patch --fuzz=0 --batch --forward -d "$topdir/SPECS" -p1 -i "$recipe/niri.spec.diff"
