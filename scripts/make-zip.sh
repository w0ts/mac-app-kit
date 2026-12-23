#!/bin/bash
# make-zip.sh <folder> <out.zip>: the folder's contents at the root of a zip.
# Without extended attributes: ditto would store them as "._" files, and an app unpacked with plain `unzip` then keeps
# those files inside, which breaks its signature.
set -euo pipefail
ditto -c -k --norsrc --noextattr --noqtn --noacl "$1" "$2"
