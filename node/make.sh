#!/bin/bash
# Step 2: build Node (hours the first time), then sign it. Result: build/runtime/node and build/runtime/icu
# JOBS=4 node/make.sh to use more cores; each job can need about 2 GB of memory.
set -o pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; . "$HERE/env.sh"; OUT="$HERE/../build/runtime"
cd "$BUILD/node-src" || exit 1
make -j"${JOBS:-2}" 2>&1 | tee "$BUILD/build.log" | grep --line-buffered -E "error:|undefined|^make.*\*\*\*" ; rc=${PIPESTATUS[0]}
[ "$rc" = 0 ] || { echo "build failed; full log: $BUILD/build.log"; exit 1; }
set -e; mkdir -p "$OUT/icu"
llvm-strip-18 -x -o "$OUT/node" out/Release/node
"${LDID:-ldid}" -S"$HERE/entitlements.plist" "$OUT/node"
[ -f "$OUT/icu/icudt77l.dat" ] || bzip2 -dkc deps/icu-small/source/data/in/icudt77l.dat.bz2 > "$OUT/icu/icudt77l.dat"
ls -l "$OUT" "$OUT/icu"
