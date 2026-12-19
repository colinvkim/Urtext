#!/bin/zsh
set -euo pipefail

recount_root="${0:A:h:h}"
cd "$recount_root"

configuration="${1:-release}"
if [[ "$configuration" != "release" && "$configuration" != "debug" ]]; then
    print -u2 "Usage: Scripts/build-app.sh [release|debug]"
    exit 2
fi

staging_directory="$(mktemp -d "${TMPDIR:-/tmp}/recount-bundle.XXXXXX")"
staged_executable=""
trap 'rm -rf "$staging_directory"; [[ -z "$staged_executable" ]] || rm -f "$staged_executable"' EXIT

# Let Xcode resolve the shared xcconfig, including inherited or conditional values.
xcodebuild -project Recount.xcodeproj -target Recount \
    -configuration "${(C)configuration}" -showBuildSettings -json \
    > "$staging_directory/settings.json"

build_setting() {
    /usr/bin/plutil -extract "0.buildSettings.$1" raw -o - "$staging_directory/settings.json"
}

app_name="$(build_setting FULL_PRODUCT_NAME)"
executable_name="$(build_setting EXECUTABLE_NAME)"
bundle_identifier="$(build_setting PRODUCT_BUNDLE_IDENTIFIER)"
info_plist="$staging_directory/Info.plist"
cp "$recount_root/Resources/Info.plist" "$info_plist"
for plist_key setting_name in \
    CFBundleDisplayName INFOPLIST_KEY_CFBundleDisplayName \
    CFBundleExecutable EXECUTABLE_NAME \
    CFBundleIdentifier PRODUCT_BUNDLE_IDENTIFIER \
    CFBundleName PRODUCT_NAME \
    CFBundleShortVersionString MARKETING_VERSION \
    CFBundleVersion CURRENT_PROJECT_VERSION \
    LSApplicationCategoryType INFOPLIST_KEY_LSApplicationCategoryType \
    NSHumanReadableCopyright INFOPLIST_KEY_NSHumanReadableCopyright; do
    setting_value="$(build_setting "$setting_name")"
    if [[ -z "$setting_value" ]]; then
        print -u2 "error: Missing app metadata build setting: $setting_name"
        exit 1
    fi
    /usr/bin/plutil -replace "$plist_key" -string "$setting_value" "$info_plist"
done
if /usr/bin/grep -Eq '\$\(|\$\{' "$info_plist"; then
    print -u2 "error: Unresolved build setting in the app's Info.plist."
    exit 1
fi

swift build --configuration "$configuration" --product Recount

app_path="$recount_root/build/$app_name"
mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Resources"
staged_executable="$(mktemp "$app_path/Contents/MacOS/.executable.XXXXXX")"
cp "$recount_root/.build/$configuration/Recount" "$staged_executable"
chmod 755 "$staged_executable"
# Replace the inode instead of overwriting pages used by a running app.
mv -f "$staged_executable" "$app_path/Contents/MacOS/$executable_name"
cp "$info_plist" "$app_path/Contents/Info.plist"
# Compile the Icon Composer icon the way Xcode does: Assets.car for Liquid Glass, plus AppIcon.icns.
/usr/bin/xcrun actool "$recount_root/Resources/AppIcon.icon" --compile "$app_path/Contents/Resources" \
    --platform macosx --minimum-deployment-target 26.0 --app-icon AppIcon \
    --output-partial-info-plist "$(mktemp -d)/AppIcon.plist" >/dev/null
# Sign as Xcode does, with the team's Apple Development certificate, so macOS can recognize Recount across builds.
# Without that certificate in the keychain, sign ad hoc.
signing_identity="-"
development_team="$(build_setting DEVELOPMENT_TEAM 2>/dev/null || true)"
if [[ -n "$development_team" ]]; then
    while read -r _ identity_hash identity_name; do
        identity_name="${identity_name#\"}"
        identity_name="${identity_name%\"}"
        if /usr/bin/security find-certificate -c "$identity_name" -p | /usr/bin/openssl x509 -noout -subject \
            | /usr/bin/grep -q "OU *= *$development_team"; then
            signing_identity="$identity_hash"
            break
        fi
    done < <(/usr/bin/security find-identity -v -p codesigning | /usr/bin/grep '"Apple Development: ')
fi
[[ "$signing_identity" != "-" ]] || print -u2 "note: No Apple Development certificate for team ${development_team:-(none)}. Signing ad hoc."
/usr/bin/codesign --force --sign "$signing_identity" --options runtime --entitlements "$recount_root/Resources/Recount.entitlements" --identifier "$bundle_identifier" "$app_path"
/usr/bin/codesign --verify --deep --strict "$app_path"
# As Xcode does: without a newer bundle date and a fresh registration, Finder and the Dock keep the last icon they cached.
touch "$app_path"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app_path"
print "Built $app_path"
