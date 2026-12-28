#!/bin/bash
# Build from a source checkout without touching an already running developer build.
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -m)" != arm64 ]] || ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "需要 Apple Silicon 和 Xcode 命令行工具。也可直接下载预编译的安装包。"
    exit 1
fi
mkdir -p build
work=$(mktemp -d "$PWD/build/installer.XXXXXX")
trap 'rm -rf "$work"' EXIT
cp Info.plist "$work/"
mkdir "$work/Scripts"
cp Scripts/build.sh Scripts/package.sh "$work/Scripts/"
ditto Sources "$work/Sources"
"$work/Scripts/build.sh"
"$work/Scripts/package.sh"
pkg="DotTodo-$(plutil -extract CFBundleShortVersionString raw Info.plist)-macOS-arm64.pkg"
mkdir -p build/installer
cp "$work/build/release/$pkg" "build/installer/$pkg"
if [[ "${DOT_TODO_NO_OPEN:-0}" != 1 ]]; then
    open "build/installer/$pkg"
fi
