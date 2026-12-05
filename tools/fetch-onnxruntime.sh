#!/bin/sh
# Puts the prebuilt ONNX Runtime 1.19.2 xcframeworks where the vendored Swift package expects them.
# Microsoft took down the package and its download.onnxruntime.ai zips, so Anthem hosts a copy as a release asset.
#   sh tools/fetch-onnxruntime.sh            # once, before swift build
# ONNX_URL overrides where the zip comes from (a mirror, or file:///path/to.zip); the checksum is always checked.
set -e
cd "$(dirname "$0")/.."
DEST=${ONNX_DEST:-Vendor/onnxruntime-swift-package-manager/binaries}
URL=${ONNX_URL:-https://github.com/Rtnkr/anthem-source/releases/download/deps-onnxruntime-1.19.2/onnxruntime-1.19.2-xcframeworks.zip}
SHA=ed5dc62819d76cd506e3bf62468ab7e718a11df3938155409257aa3ec0fe8a6c
if [ -d "$DEST/onnxruntime.xcframework" ] && [ -d "$DEST/onnxruntime_extensions.xcframework" ]; then
  echo "ONNX Runtime xcframeworks already in $DEST"; exit 0
fi
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
curl -fsSL "$URL" -o "$TMP/ort.zip"
GOT=$(shasum -a 256 "$TMP/ort.zip" | cut -d' ' -f1)
[ "$GOT" = "$SHA" ] || { echo "checksum mismatch for $URL: got $GOT, want $SHA" >&2; exit 1; }
mkdir -p "$DEST"
unzip -q "$TMP/ort.zip" -d "$DEST"
echo "ONNX Runtime xcframeworks installed in $DEST"
