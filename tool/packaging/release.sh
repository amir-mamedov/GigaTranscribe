#!/bin/bash
# Packs a built package for publication. Usage: release.sh BUILD_DIR FFMPEG_SOURCE_TAR DEST
# BUILD_DIR holds install.sh and OfflineTranscriber, as build.sh leaves them. File owners are written as root, not as the person who packs.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd -P); build=$1; src=$2; dest=$3; v=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$build/OfflineTranscriber/Transcribe.app/Contents/Info.plist")
want=$(sed -n 's/^SHA256=//p' "$here/build_ffmpeg.sh")
[ "$(shasum -a 256 "$src" | cut -c1-64)" = "$want" ] || { echo "not the ffmpeg source the package was built from" >&2; exit 1; }
mkdir "$dest"; name=GigaTranscribe-$v
tar --uid 0 --gid 0 --uname root --gname wheel --no-xattrs --no-acls --no-fflags --no-mac-metadata -czf "$dest/$name.tar.gz" -s "#^\./#$name/#" -C "$build" ./install.sh ./OfflineTranscriber
list=$(tar tvzf "$dest/$name.tar.gz")
if grep -qF -e " $(id -un) " -e "/._" <<< "$list"; then echo "the packer's name or macOS extras are in the archive" >&2; exit 1; fi
cp "$src" "$dest/"   # LGPL: the source goes next to the program
(cd "$dest" && shasum -a 256 ./*.tar.* | sed 's#\./##' > SHA256SUMS.txt); cat "$dest/SHA256SUMS.txt"
