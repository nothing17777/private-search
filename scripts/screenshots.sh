#!/bin/sh
# Regenerates docs/images from the real app, showing only the synthetic sample documents.
set -eu
cd "$(dirname "$0")/.."
sh scripts/build-app.sh
swift build -c release -j 5 --product psearch
psearch="$(swift build -c release --show-bin-path)/psearch"
work="$PWD/.build/screenshots"
app="dist/Private Search.app/Contents/MacOS/PrivateSearch"
rm -rf "$work"
mkdir -p "$work" docs/images
"$psearch" samples Eval "$work/Sample Documents"
"$psearch" --db "$work/index.sqlite" index "$work/Sample Documents" > /dev/null
"$app" --db "$work/index.sqlite" --snapshot "$PWD/docs/images" -ApplePersistenceIgnoreState YES
"$app" --db "$work/empty.sqlite" --snapshot "$PWD/docs/images" -ApplePersistenceIgnoreState YES
