#!/usr/bin/env bash
#
# Download the IBM PS/1 Model 2011 system ROM into roms/.
#
#   bash scripts/download_roms.sh
#
# The US machine has two ROMs of 128 KB, U23 with the even bytes and U28 with the odd
# ones. The image has them together, as they are at FC0000: DOS 4.01, and POST and BIOS
# from FE0000.
#
#   fc0000_us.u23_u28   12/01/89
#
# Machines for other countries have two more ROMs, U36 and U18 at F80000. They are not
# supported: the FPGA has no room for them.
#
# The image comes from the 86Box project's ROM set, at a fixed commit. Files that
# are already in roms/ and correct are not downloaded again.
#
# The ROMs are copyrighted by IBM. roms/ is in .gitignore: do not commit them.
#
# Needs curl, and sha256sum or shasum.
#
set -euo pipefail

BASE_URL=https://raw.githubusercontent.com/86Box/roms/62ec4d09156e819f365ce5fd61e17bacf877a12e/machines/ibmps1es
ROMS=$(cd "$(dirname "$0")/.." && pwd)/roms

# File in roms/, SHA-256, source image
CHIPS="
fc0000_us.u23_u28 b520dd8762a77abd3a497f3735ac546dbf753ba7642cfc665702a5ea8ffbf673 FC0000_US.BIN
"

if command -v sha256sum > /dev/null; then
    sha256() { sha256sum < "$1" | cut -d ' ' -f 1; }
else
    sha256() { shasum -a 256 < "$1" | cut -d ' ' -f 1; }
fi

mkdir -p "$ROMS"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

while read -r name sum source; do
    [ -n "$name" ] || continue

    if [ -f "$ROMS/$name" ] && [ "$(sha256 "$ROMS/$name")" = "$sum" ]; then
        echo "ok          $name"
        continue
    fi

    # Check the file before it goes into roms/, so a bad one never gets there
    curl -fsSL --retry 3 -o "$TMP/$name" "$BASE_URL/$source"
    if [ "$(sha256 "$TMP/$name")" != "$sum" ]; then
        echo "FAIL: wrong checksum for $name from $BASE_URL/$source" >&2
        exit 1
    fi
    mv "$TMP/$name" "$ROMS/$name"
    echo "downloaded  $name"
done <<< "$CHIPS"
