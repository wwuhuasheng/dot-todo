#!/bin/bash
# Package the exact signed build which passed review, without recompiling it.
set -euo pipefail
cd "$(dirname "$0")/.."
app="build/Dot todo.app"
info="$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "无效版本号" >&2; exit 1; }
out="$PWD/build/release"
name="DotTodo-$version-macOS-arm64"
cmp Info.plist "$info"
test "$(plutil -extract CFBundleIdentifier raw "$info")" = local.dottodo.capture
lipo "$app/Contents/MacOS/DotTodo" -verify_arch arm64
codesign --verify --strict "$app"
mkdir -p "$out"
stage=$(mktemp -d "$PWD/build/pkg.XXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/root"
ditto --norsrc --noextattr --noacl "$app" "$stage/root/Dot todo.app"
codesign --verify --strict "$stage/root/Dot todo.app"

# Don't let Installer relocate the package into a developer's build directory.
pkgbuild --analyze --root "$stage/root" "$stage/components.plist"
plutil -replace 0.BundleIsRelocatable -bool NO "$stage/components.plist"
plutil -replace 0.BundleOverwriteAction -string upgrade "$stage/components.plist"
pkgbuild --root "$stage/root" --component-plist "$stage/components.plist" \
    --identifier local.dottodo.capture.pkg --version "$version" \
    --install-location /Applications "$stage/$name.pkg"
(cd "$stage/root" && /usr/bin/zip -q -X -r "$stage/$name.zip" "Dot todo.app")
pkgutil --expand-full "$stage/$name.pkg" "$stage/expanded"
for file in Contents/MacOS/DotTodo Contents/Info.plist; do
    cmp "$app/$file" "$stage/expanded/Payload/Dot todo.app/$file"
done
codesign --verify --strict "$stage/expanded/Payload/Dot todo.app"
unzip -tq "$stage/$name.zip"
(cd "$stage" && shasum -a 256 "$name.pkg" "$name.zip" > SHA256SUMS.txt)
mv "$stage/$name.pkg" "$stage/$name.zip" "$stage/SHA256SUMS.txt" "$out/"
echo "已打包到 $out/$name.pkg"
