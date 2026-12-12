#!/bin/zsh
set -eu
cd "${0:A:h}/.."
dest="$HOME/Library/Caches/PhotoSignalBuild/print"
mkdir -p "$dest"
cp tools/print/package.json tools/print/package-lock.json "$dest/"
npm ci --ignore-scripts --prefix "$dest"
