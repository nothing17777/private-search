#!/bin/sh
# Runs the tests. With only the Command Line Tools, Swift Testing needs to be pointed at explicitly.
set -eu
cd "$(dirname "$0")/.."
tools=/Library/Developer/CommandLineTools/Library/Developer
if [ "$(xcode-select -p)" = /Library/Developer/CommandLineTools ] && [ -d "$tools/Frameworks/Testing.framework" ]; then
    set -- -Xswiftc -F -Xswiftc "$tools/Frameworks" -Xlinker -F -Xlinker "$tools/Frameworks" \
        -Xlinker -rpath -Xlinker "$tools/Frameworks" -Xlinker -rpath -Xlinker "$tools/usr/lib" "$@"
fi
exec swift test -j 5 "$@"
