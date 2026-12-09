#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

profile=release
if [ "${1:-}" = "--debug" ]; then
    profile=dev
fi
export MACOSX_DEPLOYMENT_TARGET=14.0
cargo build --locked --profile "$profile" --bin recount

target_dir=$(cargo metadata --no-deps --format-version 1 | /usr/bin/plutil -extract target_directory raw -o - -- -)
build_dir=$profile
if [ "$profile" = dev ]; then build_dir=debug; fi
bundle=dist/Recount.app
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 755 "$target_dir/$build_dir/recount" "$bundle/Contents/MacOS/recount"
install -m 644 resources/Info.plist "$bundle/Contents/Info.plist"
install -m 644 resources/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
/usr/bin/codesign --force --sign - --options runtime --entitlements resources/Recount.entitlements "$bundle"
/usr/bin/codesign --verify --strict "$bundle"
printf '%s\n' "$PWD/$bundle"
