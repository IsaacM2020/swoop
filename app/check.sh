#!/bin/zsh
# Build, and print only the errors.
cd "${0:A:h}"; swift build --build-tests -j 8 > .build/last.log 2>&1; r=$?
grep -E "^/.*error:|^error: .*(link|Undefined)" .build/last.log | sed 's/\x1b\[[0-9;]*m//g; s|.*/Sources/||' | sort -u | head -25
[ $r = 0 ] && echo "BUILD OK"; exit $r
