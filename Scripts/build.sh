#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
app="build/Dot todo.app"
mkdir -p "$app/Contents/MacOS"
swiftc -parse-as-library -target arm64-apple-macos14.0 Sources/DotTodo/*.swift -o "$app/Contents/MacOS/DotTodo"
cp Info.plist "$app/Contents/"
codesign --force --sign "${CODE_SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
