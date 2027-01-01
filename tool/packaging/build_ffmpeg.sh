#!/bin/bash
# Builds a minimal audio-only ffmpeg from the signed release. Usage: build_ffmpeg.sh WORKDIR  (path without spaces)
# Result: WORKDIR/out/{ffmpeg,ffprobe,LICENSE.ffmpeg.txt,CONFIGURE.txt}
set -euo pipefail
VERSION=9.0.3
SHA256=ca9648b3add91f598ae8fecdddc18d8e58adc210efff22fd14a3ed39664aa7da
FPR=FCF986EA15E6E293A5644F10B4322F04D67658D8   # published at https://ffmpeg.org/download.html
w=$1; case $w in *" "*) echo "no spaces in WORKDIR" >&2; exit 1;; esac
mkdir -p "$w/dl" "$w/out"; cd "$w/dl"
for f in ffmpeg-$VERSION.tar.xz ffmpeg-$VERSION.tar.xz.asc; do [ -f $f ] || curl -fsS --proto =https -O https://ffmpeg.org/releases/$f; done
[ -f key.asc ] || curl -fsS --proto =https -o key.asc https://ffmpeg.org/ffmpeg-devel.asc
echo "$SHA256  ffmpeg-$VERSION.tar.xz" | shasum -a 256 -c -
export GNUPGHOME; GNUPGHOME=$(mktemp -d "$w/gpg.XXXX")
gpg -q --batch --import key.asc 2>/dev/null
gpg --batch --status-fd 1 --verify ffmpeg-$VERSION.tar.xz.asc ffmpeg-$VERSION.tar.xz 2>/dev/null | grep -q "VALIDSIG $FPR"
gpgconf --kill all
rm -rf "$w/src"; mkdir "$w/src"; tar xf ffmpeg-$VERSION.tar.xz -C "$w/src" --strip-components 1; cd "$w/src"
export MACOSX_DEPLOYMENT_TARGET=14.0
args=(--arch=arm64 --cc=/usr/bin/clang --disable-everything --disable-autodetect --disable-network --disable-doc
  --disable-ffplay --disable-debug --disable-shared --enable-static --disable-avdevice --disable-swscale
  --extra-cflags="-fstack-protector-strong -D_FORTIFY_SOURCE=2"
  --enable-protocol=file,pipe
  --enable-demuxer=wav,w64,mp3,aac,flac,ogg,matroska,mov
  --enable-decoder=aac,aac_latm,mp3,mp3float,mp2,flac,vorbis,opus,alac,ac3,eac3,pcm_s16le,pcm_s16be,pcm_s24le,pcm_s24be,pcm_s32le,pcm_f32le,pcm_f64le,pcm_u8,pcm_mulaw,pcm_alaw,adpcm_ms,adpcm_ima_wav
  --enable-parser=aac,aac_latm,mpegaudio,flac,vorbis,opus,ac3
  --enable-encoder=pcm_s16le --enable-muxer=wav --enable-filter=aresample,aformat,anull,abuffer,abuffersink)
./configure "${args[@]}" > "$w/configure.log" 2>&1 || { tail -20 "$w/configure.log"; exit 1; }
make -j6 ffmpeg ffprobe > "$w/make.log" 2>&1 || { tail -30 "$w/make.log"; exit 1; }
cp ffmpeg ffprobe "$w/out/"; cp COPYING.LGPLv2.1 "$w/out/LICENSE.ffmpeg.txt"
printf 'ffmpeg %s\nsource sha256 %s\n%s\n' $VERSION $SHA256 "${args[*]}" > "$w/out/CONFIGURE.txt"
if otool -L "$w/out/ffmpeg" "$w/out/ffprobe" | grep '^	' | grep -vE '^	(/usr/lib/|/System/)'; then echo "non-system library linked" >&2; exit 1; fi
ls -l "$w/out"
