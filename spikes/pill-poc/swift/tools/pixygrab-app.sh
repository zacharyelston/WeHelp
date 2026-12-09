#!/bin/sh
# pixygrab-app.sh <out dir> [frames] [camera name]
#
# Builds pixygrab, wraps it as PixyGrab.app (macOS shows its camera prompt
# only for an app with a usage description), signs it for this Mac and runs
# it. The first run, and the first after a rebuild, may ask for camera
# access. Pictures go to <out dir>; keep them out of the repository.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
out=$(mkdir -p "$1" && cd "$1" && pwd)
frames=${2:-5}
camera=${3:-PIXY}

swift build -c release --product pixygrab --package-path "$here"
app="$here/.build/PixyGrab.app"
mkdir -p "$app/Contents/MacOS"
cp "$here/tools/PixyGrab-Info.plist" "$app/Contents/Info.plist"
cp "$here/.build/release/pixygrab" "$app/Contents/MacOS/pixygrab"
codesign -s - --force "$app"
log="$out/pixygrab.log"
open -W "$app" --stdout "$log" --stderr "$log" --args "$camera" "$out" "$frames"
cat "$log"
