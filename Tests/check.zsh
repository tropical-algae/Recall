#!/bin/zsh
# Run without opening a window, claiming a hot key or launching a target app.
set -eu
cd "${0:A:h:h}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
out="$PWD/.DerivedData/Checks"
mkdir -p "$out"
source Tests/sources.zsh
args=(-swift-version 5 -warnings-as-errors -module-cache-path "$out/ModuleCache.noindex" -parse-as-library)
xcrun swiftc $args Recall/Core/*.swift Tests/CoreChecks.swift -o "$out/CoreChecks"
"$out/CoreChecks"
xcrun swiftc $args Recall/Audio/*.swift Tests/AudioChecks.swift -o "$out/AudioChecks"
"$out/AudioChecks" Recall/Audio/Sounds
xcrun swiftc $args Recall/Core/*.swift Recall/Input/*.swift Tests/HotKeyChecks.swift -o "$out/HotKeyChecks"
"$out/HotKeyChecks"
xcrun swiftc $args Recall/App/CommandIconStore.swift Tests/IconChecks.swift -o "$out/IconChecks"
"$out/IconChecks" Recall/Recall.icns
xcrun swiftc $args Recall/Settings/LoginItemSetting.swift Tests/LoginItemChecks.swift -o "$out/LoginItemChecks"
"$out/LoginItemChecks"
xcrun swiftc $args $model_sources Tests/ModelChecks.swift -o "$out/ModelChecks"
"$out/ModelChecks"
xcrun swiftc $args Recall/Core/*.swift Recall/Input/*.swift Recall/App/CommandIconStore.swift Recall/Overlay/{InputPanel,HUDSnapshot}.swift Tests/HUDChecks.swift -o "$out/HUDChecks"
"$out/HUDChecks"
xcrun swiftc $args Recall/Core/*.swift Recall/Input/*.swift Recall/Overlay/{InputPanel,PanelMotion}.swift Tests/PrototypeChecks.swift -o "$out/PrototypeChecks"
"$out/PrototypeChecks"
if [[ "${1:-}" == "--render" ]]; then
    version=$(awk '$1 == "MARKETING_VERSION" {print $3; exit}' Config/Version.xcconfig)
    [[ -n "$version" ]] || { print -u2 "Missing MARKETING_VERSION in Config/Version.xcconfig"; exit 1; }
    plutil -create xml1 "$out/Render.plist"
    plutil -insert CFBundleShortVersionString -string "$version" "$out/Render.plist"
    xcrun swiftc $args -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$out/Render.plist" \
        $settings_sources Tests/Render.swift -o "$out/Render"
    "$out/Render" Preview
fi
