#!/bin/bash
# Download Claude Code from npm into build/runtime/cc. It is not part of this repository and is not changed.
# 2.1.112 is the last version published as JavaScript; later ones are native programs with no official iOS version.
set -eo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"; V=2.1.112; T="$HERE/build/claude-code-$V.tgz"
WANT=9FUgJ0EOvILyhIqxFKNVliebiUjL68dwpEW3eGSSe0vkVDJ1c5qMDNWc22gW3zkD7zRAqtfQPSGv0t4vMM2DPA==
mkdir -p "$HERE/build/runtime/cc"
[ -f "$T" ] || curl -fL -o "$T" "https://registry.npmjs.org/@anthropic-ai/claude-code/-/claude-code-$V.tgz"
[ "$(openssl dgst -sha512 -binary "$T" | base64 -w0)" = "$WANT" ] || { echo "checksum does not match; delete $T and try again"; exit 1; }
tar -xzf "$T" -C "$HERE/build/runtime/cc" --strip-components=1; echo "ready: build/runtime/cc"
