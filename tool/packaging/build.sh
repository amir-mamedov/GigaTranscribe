#!/bin/bash
# Assembles the self-contained tree. Usage: build.sh PROTO_DIR FFMPEG_OUT DEST [--dev]
# --dev is only for tests in a user-owned folder: it removes the single ownership-check line from the copied launch.zsh.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd -P); proto=$1; ff=$2; dest=$3; dev=${4:-}
[ ! -e "$dest" ] || { echo "already exists: $dest" >&2; exit 1; }
venv=$proto/venv-run; base=$("$venv/bin/python" -I -S -B -c 'import sys; print(sys.base_prefix)')
mkdir -p "$dest"/{bin,python/bin,python/lib,licenses}
cp "$ff/ffmpeg" "$ff/ffprobe" "$dest/bin/"
# Python: interpreter and standard library, without pip, tests, Tk and other tools
cp -L "$base/bin/python3.12" "$dest/python/bin/"
cp "$base/lib/libpython3.12.dylib" "$dest/python/lib/"
rsync -a --exclude __pycache__ --exclude site-packages --exclude test --exclude tests --exclude idlelib --exclude tkinter --exclude turtledemo \
  --exclude ensurepip --exclude lib2to3 --exclude 'config-3.12*' --exclude '_tkinter*' --exclude pydoc_data "$base/lib/python3.12" "$dest/python/lib/"
# uv writes its own folder (with the user's name) into Python
install_name_tool -id @rpath/libpython3.12.dylib "$dest/python/lib/libpython3.12.dylib" 2>/dev/null
codesign --force --sign - "$dest/python/lib/libpython3.12.dylib" 2>/dev/null
sed -i '' "s#$base#/python#g" "$dest"/python/lib/python3.12/_sysconfigdata_*.py
# Read the pins from the repository. Do not load site-packages while validating them.
"$venv/bin/python" -I -S -B "$here/packaging/stage_inputs.py" "$proto" "$dest"
rsync -a --exclude __pycache__ "$here/ot" "$dest/python/lib/python3.12/site-packages/"
# Our own files
cp "$here"/bundle/{transcribe,launch.zsh,verify.zsh,offline.sb,uninstall.sh} "$here"/{README,SECURITY}{,.ru}.md "$dest/"
cp "$here/terms.txt" "$dest/terms.default.txt"; cp "$here/../LICENSE" "$here/THIRD_PARTY.md" "$dest/"
cp -R "$here"/packaging/licenses/ "$dest/licenses/"
# The window: our own Swift code and system frameworks only. The ad hoc signature is for this Mac, integrity comes from the manifest.
app=$dest/GigaTranscribe.app; mkdir -p "$app/Contents"/{MacOS,Resources/{ru,en}.lproj}; cp "$here/app/Info.plist" "$app/Contents/"
(
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/icon.XXXXXX")
  trap 'rm -r "${tmp:?}"' EXIT
  swiftc -o "$tmp/icon" "$here/packaging/icon.swift"
  "$tmp/icon" "$tmp/AppIcon.iconset"
  iconutil -c icns "$tmp/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
)
for l in ru en; do echo '"CFBundleName" = "GigaTranscribe";' > "$app/Contents/Resources/$l.lproj/InfoPlist.strings"; done   # tells macOS which languages the app has
swiftc -swift-version 5 -parse-as-library -O -target arm64-apple-macosx15.0 -o "$app/Contents/MacOS/GigaTranscribe" "$here"/app/*.swift
xattr -cr "$app"; codesign --force --sign - --options runtime "$app"
if [ "$dev" = --dev ]; then sed -i '' '/^ot_check_owner "\$bundle" || exit 4$/d' "$dest/launch.zsh"; fi
"$dest/python/bin/python3.12" -I -S -B -X utf8 "$here/packaging/sbom.py" "$dest" "$proto" "$ff"
"$dest/python/bin/python3.12" -I -S -B -m compileall -f -q -j 4 --invalidation-mode unchecked-hash -s "$dest" "$dest/python/lib/python3.12" || true
find "$dest" -name .DS_Store -delete
xattr -cr "$dest"
# Nothing about the person who builds may be left in the package
if LC_ALL=C grep -rqaF -e "$HOME" -e "/Users/$(id -un)" "$dest"; then echo "the home folder's path is left in:" >&2; LC_ALL=C grep -rlaF -e "$HOME" -e "/Users/$(id -un)" "$dest" >&2; exit 1; fi
chmod -R u=rwX,go=rX "$dest"; chmod 755 "$dest"/{transcribe,uninstall.sh} "$app/Contents/MacOS/GigaTranscribe" "$dest"/bin/* "$dest/python/bin/python3.12"
[ -z "$(find "$dest" ! -type f ! -type d)" ] || { echo "links left in the tree" >&2; exit 1; }
(cd "$dest" && find . -type f ! -path ./MANIFEST.sha256 -print0 | LC_ALL=C sort -z | xargs -0 shasum -a 256 > MANIFEST.sha256)
echo "files $(wc -l < "$dest/MANIFEST.sha256"), $(du -sh "$dest" | cut -f1)"
hash=$(shasum -a 256 "$dest/MANIFEST.sha256" | cut -c1-64); echo "$hash"
if [ "$dev" != --dev ]; then sed "s/@MANIFEST_SHA256@/$hash/" "$here/packaging/install.sh" > "$(dirname "$dest")/install.sh"; chmod 755 "$(dirname "$dest")/install.sh"; fi
