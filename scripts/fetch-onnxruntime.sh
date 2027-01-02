#!/bin/sh
# Fetches Microsoft's ONNX Runtime for macOS (Apple silicon) from Microsoft's own GitHub release into build/onnxruntime,
# for Extract a vocal. The file is checked against its SHA-256 before it is used. Microsoft publishes no Intel Mac
# build of this version, so on an Intel Mac this does nothing and Booth says Extract a vocal needs Apple silicon.
set -e
cd "$(dirname "$0")/.."
VERSION=1.24.4
SHA256=93787795f47e1eee369182e43ed51b9e5da0878ab0346aecf4258979b8bba989
OUT=build/onnxruntime
if [ "$(uname -m)" != "arm64" ]; then echo "ONNX Runtime: skipped, this Mac isn't Apple silicon"; exit 0; fi
if [ -f "$OUT/VERSION_NUMBER" ] && [ "$(cat "$OUT/VERSION_NUMBER")" = "$VERSION" ] && [ -f "$OUT/lib/libonnxruntime.dylib" ]; then exit 0; fi
NAME=onnxruntime-osx-arm64-$VERSION
TGZ=build/$NAME.tgz
mkdir -p build
curl -fsSL --retry 3 -o "$TGZ.part" "https://github.com/microsoft/onnxruntime/releases/download/v$VERSION/$NAME.tgz"
GOT=$(shasum -a 256 "$TGZ.part" | cut -d' ' -f1)
if [ "$GOT" != "$SHA256" ]; then rm -f "$TGZ.part"; echo "ONNX Runtime download didn't match its checksum" >&2; exit 1; fi
mv "$TGZ.part" "$TGZ"
rm -rf "$OUT" "build/$NAME"
tar -xzf "$TGZ" -C build
mv "build/$NAME" "$OUT"
rm -f "$TGZ"
echo "ONNX Runtime $VERSION ready in $OUT"
