#!/bin/zsh
# Build a Universal release for local review or GitHub Releases. Never install it.
set -euo pipefail
cd "${0:A:h:h}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
[[ $# == 0 || ( $# == 1 && "${1:-}" == --build-only ) ]] ||
    { print -u2 'Usage: zsh Tools/release.zsh [--build-only]'; exit 2; }

version=$(awk '$1 == "MARKETING_VERSION" {print $3; exit}' Config/Version.xcconfig)
number=$(awk '$1 == "CURRENT_PROJECT_VERSION" {print $3; exit}' Config/Version.xcconfig)
[[ "$version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' && "$number" =~ '^[1-9][0-9]*$' ]] ||
    { print -u2 "Invalid version or build number in Config/Version.xcconfig"; exit 1; }
print "Building Recall $version ($number)"
xcodebuild -quiet -project Recall.xcodeproj -scheme Recall -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$PWD/.DerivedData" \
  'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO SWIFT_TREAT_WARNINGS_AS_ERRORS=YES build

app="$PWD/.DerivedData/Build/Products/Release/Recall.app"
plist="$app/Contents/Info.plist"
[[ $(plutil -extract CFBundleShortVersionString raw "$plist") == "$version" &&
   $(plutil -extract CFBundleVersion raw "$plist") == "$number" ]] ||
    { print -u2 "Built app disagrees with Config/Version.xcconfig"; exit 1; }
archs=$(lipo -archs "$app/Contents/MacOS/Recall")
for arch in arm64 x86_64; do
    [[ " $archs " == *" $arch "* ]] || { print -u2 "Missing $arch in $archs"; exit 1; }
done
codesign --verify --all-architectures --deep --strict "$app"
for clip in Recall/Audio/Sounds/*.wav; do
    cmp "$clip" "$app/Contents/Resources/${clip:t}"
done
for arch in arm64 x86_64; do
    entitlements=$(codesign -d --arch "$arch" --entitlements - --xml "$app")
    if [[ "$entitlements" == *com.apple.security.get-task-allow* ]]; then
        print -u2 "Refusing to package a debuggable $arch release"
        exit 1
    fi
done
if [[ "${1:-}" == --build-only ]]; then exit 0; fi

mkdir -p build
ditto "$app" build/Recall.app
zsh Tools/dmg.zsh
