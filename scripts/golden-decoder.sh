#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
cache="${GOLDEN_DECODER_CACHE:-.build/golden-zstd-1.5.7}"
mkdir -p "$cache"
# DICTATOR_ARCHS="arm64 x86_64" builds one zstd slice per arch and lipos them
# into $cache/dictator-unzstd. Unset (or a single arch) keeps the plain native
# build in $cache/dictator-unzstd exactly as before.
NATIVE_ARCH="$(uname -m)"
ARCHS="${DICTATOR_ARCHS:-$NATIVE_ARCH}"

build_one() {
  local arch="$1" dest="$2"
  if [ -x "$dest" ] && file "$dest" | grep -q "$arch"; then
    return
  fi
  local stage
  stage=$(mktemp -d "$cache/src-$arch.XXXXXX")
  trap 'rm -rf "$stage"' RETURN
  curl -q -fsSL --retry 3 --max-time 120 https://codeload.github.com/facebook/zstd/tar.gz/refs/tags/v1.5.7 -o "$stage/source.tar.gz"
  local digest
  digest=$(shasum -a 256 "$stage/source.tar.gz" | cut -d' ' -f1)
  [ "$digest" = 37d7284556b20954e56e1ca85b80226768902e2edabd3b649e9e72c0c9012ee3 ]
  tar -xzf "$stage/source.tar.gz" -C "$stage"
  mkdir -p "$(dirname "$dest")"
  if [ "$arch" = "$NATIVE_ARCH" ]; then
    MACOSX_DEPLOYMENT_TARGET=14.0 make -C "$stage/zstd-1.5.7/programs" HAVE_ZLIB=0 HAVE_LZMA=0 HAVE_LZ4=0 zstd-decompress >&2
  else
    MACOSX_DEPLOYMENT_TARGET=14.0 make -C "$stage/zstd-1.5.7/programs" CC="cc -arch $arch" HAVE_ZLIB=0 HAVE_LZMA=0 HAVE_LZ4=0 zstd-decompress >&2
  fi
  cp "$stage/zstd-1.5.7/LICENSE" "$cache/LICENSE"
  mv "$stage/zstd-1.5.7/programs/zstd-decompress" "$dest"
  rm -rf "$stage"
  trap - RETURN
}

if [ "$(echo $ARCHS | wc -w | tr -d ' ')" = "1" ]; then
  build_one "$ARCHS" "$cache/dictator-unzstd"
else
  slices=""
  for arch in $ARCHS; do
    build_one "$arch" "$cache/$arch/dictator-unzstd"
    slices="$slices $cache/$arch/dictator-unzstd"
  done
  # shellcheck disable=SC2086
  lipo -create $slices -output "$cache/dictator-unzstd.merged"
  mv "$cache/dictator-unzstd.merged" "$cache/dictator-unzstd"
fi
