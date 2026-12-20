#!/bin/zsh
set -euo pipefail

cd "${0:A:h}"
zsh build.sh
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
staging="$(mktemp -d "$PWD/build/dmg-stage.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
ditto build/Mend.app "$staging/Mend.app"
ln -s /Applications "$staging/Applications"
hdiutil create -quiet -volname "Mend $version" -srcfolder "$staging" \
  -format UDZO -ov "build/Mend-$version.dmg"
hdiutil verify "build/Mend-$version.dmg"
print "Built $PWD/build/Mend-$version.dmg"
