#!/bin/bash
# Step 1: get Node's source, apply the iOS patch, and configure it.
set -eo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/env.sh"
for t in clang-18 llvm-ar-18 ccache git python3 make; do command -v $t >/dev/null || { echo "missing: $t (see README, Requirements)"; exit 1; }; done
mkdir -p "$BUILD"; cd "$BUILD"
[ -d node-src/.git ] || git clone --depth 1 --branch $NODE_VERSION https://github.com/nodejs/node.git node-src
cd node-src
if git apply --check "$HERE/node-$NODE_VERSION-ios.patch" 2>/dev/null; then git apply "$HERE/node-$NODE_VERSION-ios.patch"; echo "patch applied"
elif git apply --check -R "$HERE/node-$NODE_VERSION-ios.patch" 2>/dev/null; then echo "patch was already applied"
else echo "the patch does not fit this source; delete $BUILD/node-src and run again"; exit 1; fi
python3 configure --dest-os=ios --dest-cpu=arm64 --cross-compiling --with-intl=small-icu --without-npm \
  --without-node-snapshot --without-node-code-cache --without-inspector --openssl-no-asm
echo "configured; next: node/make.sh"
