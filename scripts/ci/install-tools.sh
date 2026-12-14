#!/bin/bash
# Use an empty temporary directory to avoid changing the user's installed tools.
set -euo pipefail
cd "${1:?Pass a fresh temporary directory}"
curl -fsSL --retry 3 -o xcodegen.zip \
  https://github.com/yonaskolb/XcodeGen/releases/download/2.46.0/xcodegen.zip
curl -fsSL --retry 3 -o relate \
  https://github.com/relatedb/relate/releases/download/v1.6.0/relate-darwin-arm64
shasum -a 256 -c - <<'CHECKSUMS'
4d9e34b62172d645eed6457cac13fc222569974098ef4ee9c3368bedf0196806  xcodegen.zip
95e71a754ec01b482e787b3e8ebc79eb2849683978412a7f03515dec5680f16b  relate
CHECKSUMS
unzip -q xcodegen.zip
chmod +x relate
./xcodegen/bin/xcodegen --version
./relate --version
