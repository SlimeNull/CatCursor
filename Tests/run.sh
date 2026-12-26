#!/bin/zsh
set -eu
cd "${0:A:h}/.."
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

xcrun swiftc Native/{Animation,Legs}.swift Tests/AnimationTests.swift -o "$stage/animation"
"$stage/animation"
xcrun swiftc -O -whole-module-optimization Native/{Animation,Legs,Contour,Markings,PetDrawing,Yarn}.swift Tests/RenderingTests.swift -o "$stage/rendering"
"$stage/rendering"

xcrun swiftc -O -whole-module-optimization Native/{Animation,Legs,Contour,Markings,PetDrawing,SleepCycle}.swift Tests/SleepTests.swift -o "$stage/sleep"
"$stage/sleep"

app="dist/猫猫光标.app"
codesign --verify --strict "$app"
if otool -L "$app/Contents/MacOS/CatCursor" | grep -Eq 'WebKit|JavaScriptCore' ||
    find "$app" \( -name '*.js' -o -name '*.html' \) | grep -q .; then
    echo "Unexpected web dependency in macOS app" >&2
    exit 1
fi

# Optional differential test. Only the test oracle runs the original JavaScript.
if [[ ${1:-} == --reference ]]; then
    xcrun swiftc -O -whole-module-optimization Native/{Animation,Legs,Contour,Markings,PetDrawing}.swift Tests/ReferenceTests.swift -o "$stage/reference"
    xcrun swiftc -O -whole-module-optimization Native/{Animation,Legs}.swift Tests/TimingTests.swift -o "$stage/timing"
    node Tests/timing.cjs | "$stage/timing"
    node Tests/reference.cjs | "$stage/reference"
fi
