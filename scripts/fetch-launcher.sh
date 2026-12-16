#!/bin/bash
# Fetch the prebuilt Rust launcher staticlib (built by .github/workflows/build-launcher.yml).
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
V="$ROOT/FreefallIOS/Vendor"
mkdir -p "$V"
if [ ! -f "$V/libpoki_launcher.a" ]; then
  curl -fsSL --retry 3 -o /tmp/libpoki_launcher.a.gz \
    "https://github.com/stitchcc626/freefall-ios/releases/download/launcher-v1/libpoki_launcher.a.gz"
  gunzip -c /tmp/libpoki_launcher.a.gz > "$V/libpoki_launcher.a"
fi
ls -la "$V/libpoki_launcher.a"
