#!/bin/bash
# Lists every compile error in the app and its unit tests without building. Run from the top of a
# checkout on a Mac.
set -o pipefail
out=$(mktemp -d)
flags=(-swift-version 5 -D DEBUG -target arm64-apple-ios17.0-simulator -j 4)
platform=$(xcrun -sdk iphonesimulator --show-sdk-platform-path)

report() {  # log, what
  sed "s|$PWD/||" "$1" | grep -E "^[^ ]+: (error|fatal error)|^error:" | sort -u | head -200
  echo "--- $2: $(sed "s|$PWD/||" "$1" | grep -E "^[^ ]+: error" | sort -u | wc -l | tr -d ' ') errors"
  sed "s|$PWD/||" "$1" | grep -E "^(ParkTrac/Pocket|ParkTracTests/Pocket).*warning" | sort -u | head -60
}

xcodebuild -version
find ParkTrac -name "*.swift" > "$out/app.txt"
xcrun -sdk iphonesimulator swiftc -typecheck "${flags[@]}" -module-name ParkTrac \
  -continue-building-after-errors @"$out/app.txt" > "$out/app.log" 2>&1 || failed=1
report "$out/app.log" "app"

# The tests import the app, so they need its module, which a broken app can't give
if [ -z "$failed" ]; then
  xcrun -sdk iphonesimulator swiftc -emit-module "${flags[@]}" -module-name ParkTrac -enable-testing \
    -emit-module-path "$out/ParkTrac.swiftmodule" @"$out/app.txt" > "$out/module.log" 2>&1 || { failed=1; tail -20 "$out/module.log"; }
  find ParkTracTests -name "*.swift" > "$out/tests.txt"
  xcrun -sdk iphonesimulator swiftc -typecheck "${flags[@]}" -module-name ParkTracTests -I "$out" \
    -F "$platform/Developer/Library/Frameworks" -I "$platform/Developer/usr/lib" \
    -continue-building-after-errors @"$out/tests.txt" > "$out/tests.log" 2>&1 || failed=1
  report "$out/tests.log" "tests"
fi
exit "${failed:-0}"
