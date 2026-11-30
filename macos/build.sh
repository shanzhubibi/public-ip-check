#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
output_dir="${1:-$PWD/dist}"
mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd)"
app="$output_dir/Public IP Check.app"
if [[ -e "$app" || -L "$app" ]]; then
    echo "目标已存在，请选择空的输出目录：$app" >&2
    exit 1
fi
scratch="$(mktemp -d "${TMPDIR:-/tmp}/public-ip-check.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
stage="$scratch/Public IP Check.app"
mkdir -p "$stage/Contents/MacOS" "$stage/Contents/Resources"
for arch in arm64 x86_64; do
    /usr/bin/xcrun swiftc -target "${arch}-apple-macosx14.0" -swift-version 6 -O \
        -module-cache-path "$scratch/modules" Sources/PublicIP/*.swift \
        -o "$scratch/PublicIP-$arch"
done
/usr/bin/xcrun lipo -create "$scratch/PublicIP-arm64" "$scratch/PublicIP-x86_64" \
    -output "$stage/Contents/MacOS/PublicIP"
architectures=" $(/usr/bin/xcrun lipo -archs "$stage/Contents/MacOS/PublicIP") "
[[ "$architectures" == *" arm64 "* && "$architectures" == *" x86_64 "* ]]
cp Info.plist "$stage/Contents/"
cp Assets/AppIcon.icns "$stage/Contents/Resources/"
/usr/bin/plutil -lint "$stage/Contents/Info.plist" Entitlements.plist
/usr/bin/codesign --force --sign - --entitlements Entitlements.plist "$stage"
/usr/bin/codesign --verify --strict "$stage"
mv "$stage" "$app"
printf '%s\n' "$app"
