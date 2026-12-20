#!/bin/zsh
set -euo pipefail

cd "${0:A:h}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
sdk="$(xcrun --show-sdk-path)"
mkdir -p build/ModuleCache build/Mend.app/Contents/MacOS build/Mend.app/Contents/Resources
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"

iconset="build/Mend.iconset"
mkdir -p "$iconset"
sips -s format png -z 1024 1024 Assets/MendMonogramIcon.png \
  --out "$iconset/icon_512x512@2x.png" >/dev/null
for size in 16 32 128 256 512; do
  sips -s format png -z "$size" "$size" "$iconset/icon_512x512@2x.png" \
    --out "$iconset/icon_${size}x${size}.png" >/dev/null
  if [[ "$size" -lt 512 ]]; then
    double=$((size * 2))
    sips -s format png -z "$double" "$double" "$iconset/icon_512x512@2x.png" \
      --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
  fi
done
python3 Assets/make-icns.py "$iconset" build/Mend.app/Contents/Resources/Mend.icns
cp Assets/MendMenuBarTemplate.png build/Mend.app/Contents/Resources/
cp Assets/MendDockIcon.png build/Mend.app/Contents/Resources/

pin="9e9dcbe4f05e322a35e818c256b3e960c3a74f28"
actual="$(git -C Vendor/mediaremote-adapter rev-parse HEAD)"
[[ "$actual" == "$pin" ]] || { print -u2 "MediaRemote adapter commit mismatch"; exit 1; }
if [[ ! -d build/mediaremote-adapter/MediaRemoteAdapter.framework ]]; then
  cmake -S Vendor/mediaremote-adapter -B build/mediaremote-adapter -DCMAKE_BUILD_TYPE=Release
  cmake --build build/mediaremote-adapter --config Release -j 4
fi

for architecture in arm64 x86_64; do
  xcrun swiftc -swift-version 5 -parse-as-library -O \
    -target "${architecture}-apple-macosx14.0" -sdk "$sdk" \
    -framework AppKit -framework ApplicationServices -framework SwiftUI -framework EventKit -framework CoreLocation \
    Sources/*.swift Sources/Hairline/*/*.swift ../OneFocus/Sources/OneThingFeature.swift \
    -o "build/Mend-${architecture}"
done
lipo -create build/Mend-arm64 build/Mend-x86_64 -output build/Mend.app/Contents/MacOS/Mend
cp Info.plist build/Mend.app/Contents/Info.plist
ditto build/mediaremote-adapter/MediaRemoteAdapter.framework build/Mend.app/Contents/Resources/MediaRemoteAdapter.framework
cp Vendor/mediaremote-adapter/bin/mediaremote-adapter.pl build/Mend.app/Contents/Resources/
cp Vendor/mediaremote-adapter/LICENSE build/Mend.app/Contents/Resources/MediaRemoteAdapter-LICENSE.txt
codesign --force --deep --sign - build/Mend.app
print "Built $PWD/build/Mend.app"
