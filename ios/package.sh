#!/bin/sh
# Wraps the iPhone build of the app in an unsigned .ipa: Payload/Tally.app
# with the binary and Info.plist, zipped. Sideloadly signs it with an Apple ID
# when installing.
#
# ios/package.sh <binary> <build number> <output .ipa>
set -eu

binary=$1
build=$2
out=$3

work=$(mktemp -d)
app="$work/Payload/Tally.app"
mkdir -p "$app"

here=$(dirname "$0")
cp "$binary" "$app/tally"
sed "s/BUILD_NUMBER/$build/" "$here/Info.plist" > "$app/Info.plist"
cp "$here/AppIcon60x60@2x.png" "$here/AppIcon60x60@3x.png" "$app/"
# iOS expects the bundle type marker next to Info.plist.
printf 'APPL????' > "$app/PkgInfo"

mkdir -p "$(dirname "$out")"
out_abs="$(cd "$(dirname "$out")" && pwd)/$(basename "$out")"
rm -f "$out_abs"
(cd "$work" && zip -qr "$out_abs" Payload)
rm -rf "$work"
echo "$out_abs"
