#!/bin/bash
# Select an SDK compatible with the active compiler without changing system files.
set -eu
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CACHE="$ROOT/tmp/studio"
mkdir -p "$CACHE"
DEVELOPER="$(xcode-select -p)"
flags=(-target "$(uname -m)-apple-macosx14.0" -module-cache-path "$CACHE/swift-cache")
if [[ -d "$DEVELOPER/SDKs/MacOSX14.5.sdk" && "$(swiftc --version)" == *"version 5.10"* ]]; then
    export SDKROOT="$DEVELOPER/SDKs/MacOSX14.5.sdk"
else
    export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
fi
entry="$DEVELOPER/usr/include/swift"
if [[ -f "$entry/bridging.modulemap" && -f "$entry/module.modulemap" ]] && grep -q 'module SwiftBridging' "$entry/bridging.modulemap" && grep -q 'module SwiftBridging' "$entry/module.modulemap"; then
    # Some installations retain a duplicate SwiftBridging declaration after a CLT upgrade.
    if [[ ! -s "$CACHE/overlay.json" ]]; then
        touch "$CACHE/empty.modulemap"
        printf '{"version":0,"roots":[{"type":"file","name":"%s/module.modulemap","external-contents":"%s/empty.modulemap"}]}\n' "$entry" "$CACHE" > "$CACHE/overlay.json"
    fi
    flags+=(-vfsoverlay "$CACHE/overlay.json")
fi
exec swiftc -sdk "$SDKROOT" "${flags[@]}" "$@"
