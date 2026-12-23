#!/bin/sh
# Assembles "Private Search.app" from the Swift package and signs it ad hoc (no developer account needed).
set -eu
cd "$(dirname "$0")/.."
swift build -c release -j 5 --product PrivateSearchApp
app="dist/Private Search.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/PrivateSearchApp" "$app/Contents/MacOS/PrivateSearch"
cp scripts/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - --options runtime "$app"
echo "Built $app"
