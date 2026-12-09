#!/bin/sh
# Build the pill index from an RxNorm Current Prescribable Content zip and put
# the on-device copy where the iOS proof of concept bundles it.
#
#   ./prepare.sh RxNorm_full_prescribe_MMDDYYYY.zip
set -eu
[ $# -eq 1 ] || { echo "usage: $0 RxNorm_full_prescribe_MMDDYYYY.zip" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
python3 "$here/build_index.py" "$1" "$here/pills.sqlite"
python3 "$here/export_index.py" "$here/pills.sqlite" "$here/ios/PillPoC/pills.tsv"
echo "Next: cd $here/ios && xcodegen generate && open PillPoC.xcodeproj"
