#!/bin/bash
# Create a candidate on the designated release Mac. Never install, publish or create keys.
set +x
set -euo pipefail
umask 077
cd "$(dirname "$0")"
stop_release() { printf '%s\n' "$1" >&2; exit 1; }
if (( $# > 1 )) || { (( $# == 1 )) && [[ "$1" != --preflight ]]; }; then
    stop_release 'Usage: bash release.sh [--preflight]'
fi
: "${DEVELOPMENT_TEAM:?Set the existing Apple Developer team ID}"
: "${NOTARY_PROFILE:?Set the name of an existing notarytool Keychain profile}"
[[ "$DEVELOPMENT_TEAM" =~ ^[A-Z0-9]{10}$ ]] || stop_release 'Invalid Apple Developer team ID.'
[[ "$NOTARY_PROFILE" != -* && "$NOTARY_PROFILE" != *[[:cntrl:]]* ]] || stop_release 'Invalid notarization profile name.'
status="$(git status --porcelain --untracked-files=normal)" || stop_release 'Cannot verify the checkout.'
[[ -z "$status" ]] || stop_release 'Use a clean release checkout.'

# Only the requested team's valid distribution identity qualifies. Keep names and IDs private.
if ! /usr/bin/security find-identity -v -p codesigning 2>/dev/null |
    /usr/bin/grep -E '"Developer ID Application: .+ \('"$DEVELOPMENT_TEAM"'\)"[[:space:]]*$' >/dev/null; then
    stop_release 'No usable Developer ID Application identity for this team.'
fi
name="Luzia Universal Typo Correcter"
mkdir -p build
stage="$(mktemp -d "$PWD/build/typo.XXXXXXXX")"
archive="$stage/Typo.xcarchive"
packages="$stage/packages"
exported="$stage/export"
options="$stage/export.plist"
common=(-project "$name.xcodeproj" -scheme "$name" -destination 'generic/platform=macOS'
        -clonedSourcePackagesDirPath "$packages" -onlyUsePackageVersionsFromResolvedFile
        -derivedDataPath "$stage/derived")

# Resolve into this private staging directory. Never use a global Sparkle binary.
/usr/bin/xcodebuild "${common[@]}" -resolvePackageDependencies >/dev/null 2>&1 ||
    stop_release 'Cannot resolve the pinned release packages.'
tools="$packages/artifacts/sparkle/Sparkle/bin"
signer="$tools/sign_update"
[[ -x "$tools/generate_keys" && -x "$signer" ]] || stop_release 'Missing pinned Sparkle tools.'
key="$(/usr/bin/plutil -extract SUPublicEDKey raw -o - Config/Info.plist)" ||
    stop_release 'Missing Sparkle public key.'
[[ "$key" =~ ^[A-Za-z0-9+/]{43}=$ ]] || stop_release 'Invalid Sparkle public key.'
# In Sparkle 2.11, -p looks up the existing public key and never creates a key pair.
if ! existing="$("$tools/generate_keys" -p 2>/dev/null)" || [[ "$existing" != "$key" ]]; then
    stop_release 'The existing Sparkle signing key is unavailable or does not match Typo.'
fi
unset existing
/usr/bin/xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" --output-format plist \
    </dev/null >/dev/null 2>&1 || stop_release 'Cannot authenticate the notarization profile with Apple.'
if [[ "${1:-}" == --preflight ]]; then
    echo 'Release preflight passed. No archive built or submitted.'
    exit 0
fi

/usr/bin/xcodebuild "${common[@]}" -configuration Release -archivePath "$archive" \
    DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" ENABLE_HARDENED_RUNTIME=YES archive
cat > "$options" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>method</key><string>developer-id</string>
<key>teamID</key><string>$DEVELOPMENT_TEAM</string>
<key>signingStyle</key><string>automatic</string>
</dict></plist>
XML
/usr/bin/xcodebuild -exportArchive -archivePath "$archive" -exportOptionsPlist "$options" -exportPath "$exported"
app="$exported/$name.app"
info="$app/Contents/Info.plist"
ent="$stage/entitlements.plist"
read_bundle_value() { /usr/bin/plutil -extract "$1" raw -o - "$info"; }
[[ "$(read_bundle_value CFBundleIdentifier)" == "luzia.Luzia-Universal-Typo-Correcter" ]]
[[ "$(read_bundle_value SUFeedURL)" == "https://raw.githubusercontent.com/Wolbyworld/macOS_universal_typo_corrector/main/appcast.xml" ]]
[[ "$(read_bundle_value SUEnableInstallerLauncherService)" == true ]]
[[ "$(read_bundle_value SUPublicEDKey)" == "$key" ]] || stop_release 'The archive has a different Sparkle key.'
for item in LuziaProxySecret LuziaProxyURL LuziaEnterpriseMode; do
    if /usr/bin/plutil -extract "$item" xml1 -o - "$info" >/dev/null 2>&1; then
        echo "Remove legacy build configuration." >&2
        exit 1
    fi
done
/usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
/usr/bin/codesign -dvvv "$app" 2> "$stage/signing.txt"
grep -q '^Authority=Developer ID Application:' "$stage/signing.txt"
grep -q "^TeamIdentifier=$DEVELOPMENT_TEAM$" "$stage/signing.txt"
grep -q 'flags=.*runtime' "$stage/signing.txt"
grep -q '^Timestamp=' "$stage/signing.txt"
xcrun swift Scripts/ReadEntitlements.swift "$app" > "$ent"
/usr/bin/plutil -lint "$ent"
read_entitlement() { /usr/libexec/PlistBuddy -c "Print :$1" "$ent"; }
[[ "$(read_entitlement com.apple.security.app-sandbox)" == true ]]
[[ "$(read_entitlement com.apple.security.network.client)" == true ]]
[[ "$(read_entitlement com.apple.application-identifier)" == "$DEVELOPMENT_TEAM.$(read_bundle_value CFBundleIdentifier)" ]]
for unsafe in get-task-allow cs.disable-library-validation cs.allow-unsigned-executable-memory; do
    if [[ "$(read_entitlement com.apple.security.$unsafe 2>/dev/null || true)" == true ]]; then
        echo "Unsafe distribution entitlement." >&2
        exit 1
    fi
done
for suffix in spki spks; do
    read_entitlement com.apple.security.temporary-exception.mach-lookup.global-name |
        grep -Fq "luzia.Luzia-Universal-Typo-Correcter-$suffix"
done
/usr/bin/ditto -c -k --keepParent "$app" "$stage/submission.zip"
/usr/bin/xcrun notarytool submit "$stage/submission.zip" --keychain-profile "$NOTARY_PROFILE" \
    --wait --output-format plist > "$stage/notary.plist" 2>/dev/null || stop_release 'Notarization request failed.'
[[ "$(plutil -extract status raw -o - "$stage/notary.plist")" == Accepted ]]
xcrun stapler staple "$app"
xcrun stapler validate "$app"
/usr/bin/codesign --verify --deep --strict "$app"
/usr/sbin/spctl --assess --type execute --verbose "$app"
candidate="$stage/Typo-$(read_bundle_value CFBundleShortVersionString)-$(read_bundle_value CFBundleVersion).zip"
/usr/bin/ditto -c -k --keepParent "$app" "$candidate"
"$signer" "$candidate" > "$stage/enclosure.txt"
xcrun swift Scripts/VerifyUpdate.swift "$key" "$candidate" "$stage/enclosure.txt"
shasum -a 256 "$candidate" > "$stage/SHA256.txt"
printf 'Verified candidate %s\n' "$candidate"
