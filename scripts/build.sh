#!/bin/zsh
set -eu
cd "${0:A:h}/.."
if [[ -n "${PHOTOSIGNAL_BUILD_APP:-}" ]]; then
  export PHOTOSIGNAL_PRODUCTS_DIR="${PHOTOSIGNAL_BUILD_APP:h}"
fi
exec zsh scripts/build-products.sh
