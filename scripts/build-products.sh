#!/bin/zsh
# Keep compiler caches, dependencies and signed products outside synced folders.
set -eu
cd "${0:A:h}/.."
CACHE="${PHOTOSIGNAL_BUILD_ROOT:-$HOME/Library/Caches/PhotoSignalBuild}"
OUT="${PHOTOSIGNAL_PRODUCTS_DIR:-$CACHE/products}"
CONFIG="${PHOTOSIGNAL_CONFIGURATION:-release}"
mkdir -p "$CACHE" "$OUT"
swift build --scratch-path "$CACHE/swift" -c "$CONFIG"
BIN=$(swift build --scratch-path "$CACHE/swift" -c "$CONFIG" --show-bin-path)
python3 scripts/package_products.py "$BIN" "$OUT"
