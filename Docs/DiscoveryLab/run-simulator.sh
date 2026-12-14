#!/bin/bash
# Run a disposable in-memory experiment. The Better Podcasts app and its store are never opened.
set -euo pipefail
cd "$(dirname "$0")/../.."
scratch="$PWD/.build/DiscoveryLab"
mkdir -p "$scratch"
if [[ -z "${BP_PRODUCTS:-}" ]]; then
    xcodebuild -quiet -project BetterPodcasts.xcodeproj -scheme BetterPodcasts \
        -configuration Debug -destination 'generic/platform=iOS Simulator' \
        -derivedDataPath "$scratch/DerivedData" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build
    BP_PRODUCTS="$scratch/DerivedData/Build/Products/Debug-iphonesimulator"
fi
xcrun --sdk iphonesimulator swiftc -swift-version 6 -module-cache-path "$scratch/Modules" \
    -target arm64-apple-ios17.0-simulator -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" \
    -I "$BP_PRODUCTS" -I "$BP_PRODUCTS/include" -L "$BP_PRODUCTS" "$BP_PRODUCTS/Relate.o" \
    -lrelate_ffi Docs/DiscoveryLab/DiscoveryProbe.swift -o "$scratch/probe"
xcrun simctl spawn "${BP_SIMULATOR:-booted}" "$scratch/probe"
