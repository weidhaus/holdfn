#!/bin/bash
# Archives HoldFn for iPhone (Release) and uploads it to App Store Connect for TestFlight.
#
#   scripts/ios-release.sh            # archive, check, export and upload
#   scripts/ios-release.sh --dry-run  # unsigned archive and the same checks; no Apple account needed
#   scripts/ios-release.sh --lab      # with the Call Lab (CALL_LAB), for internal testers only
#
# --lab and --dry-run combine. The upload signs in with an App Store Connect
# API key, taken from the environment so it never lands in the repository:
#   ASC_KEY_PATH   path to the AuthKey_<id>.p8 file
#   ASC_KEY_ID     the key's ID
#   ASC_ISSUER_ID  the issuer ID (App Store Connect → Users and Access → Integrations)
# BUILD_NUMBER overrides the build number. The default is a UTC timestamp, so
# every upload gets a new, increasing one without editing the project.
set -euo pipefail
cd "$(dirname "$0")/.."

DRY_RUN=0
LAB=0
for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=1 ;;
        --lab) LAB=1 ;;
        *) echo "usage: $0 [--dry-run] [--lab]" >&2; exit 2 ;;
    esac
done

OUT=dist/ios
ARCHIVE="$OUT/HoldFn.xcarchive"
BUILD_NUMBER="${BUILD_NUMBER:-$(date -u +%Y%m%d%H%M)}"
rm -rf "$ARCHIVE" "$OUT/export"
mkdir -p "$OUT"

# A command-line build setting reaches every target, so the app and the
# widget extension share the build number. CALL_LAB_CONDITION is empty unless --lab;
# the app target adds it to its compilation conditions.
ARCHIVE_CMD=(xcodebuild -project iOS/HoldFn.xcodeproj -scheme HoldFn -configuration Release
             -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" -quiet
             CURRENT_PROJECT_VERSION="$BUILD_NUMBER")
# Always on the command line: an exported CALL_LAB_CONDITION would otherwise reach a release build.
if [[ $LAB == 1 ]]; then ARCHIVE_CMD+=(CALL_LAB_CONDITION=CALL_LAB); else ARCHIVE_CMD+=(CALL_LAB_CONDITION=); fi

# What App Store Connect would reject after a long upload, and what the spec
# needs (§8.1): an extension whose version differs from the app's, a missing
# export-compliance key, Info.plist key, icon or privacy manifest, an icon with
# alpha, a simulator build; network code of HoldFn's own outside the cloud summaries, FluidAudio or MLX in the
# widget extension. The icon is Branding/HoldFn.icon, compiled by
# actool into Assets.car: the layered stack iOS 26 draws with Liquid Glass and
# flattened 1024 px images for the App Store, which must be opaque.
check_archive() {
    local app="$ARCHIVE/Products/Applications/HoldFn.app"
    local widgets="$app/PlugIns/HoldFnWidgets.appex"
    local fail=0
    key() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Info.plist" 2>/dev/null || true; }
    expect() { [[ "$1" == "$2" ]] || { echo "✗ $3 is '$1', expected '$2'" >&2; fail=1; }; }
    expect "$(key "$app" CFBundleIdentifier)" com.holdfn.HoldFn "app bundle id"
    expect "$(key "$widgets" CFBundleIdentifier)" com.holdfn.HoldFn.widgets "widgets bundle id"
    expect "$(key "$app" CFBundleDisplayName)" HoldFn "display name"
    expect "$(key "$app" DTPlatformName)" iphoneos "platform"
    expect "$(key "$app" MinimumOSVersion)" 26.0 "minimum iOS"
    expect "$(key "$widgets" CFBundleVersion)" "$BUILD_NUMBER" "widgets build number"
    expect "$(key "$widgets" CFBundleShortVersionString)" "$(key "$app" CFBundleShortVersionString)" "widgets version"
    expect "$(ls "$app/PlugIns")" HoldFnWidgets.appex "extensions"
    expect "$(key "$app" CFBundleVersion)" "$BUILD_NUMBER" "app build number"
    expect "$(key "$app" ITSAppUsesNonExemptEncryption)" false "ITSAppUsesNonExemptEncryption"
    expect "$(key "$app" NSSupportsLiveActivities)" true "NSSupportsLiveActivities"
    expect "$(key "$app" UIBackgroundModes:0)" audio "UIBackgroundModes"
    expect "$(key "$app" UIFileSharingEnabled)" true "UIFileSharingEnabled"
    expect "$(key "$app" LSSupportsOpeningDocumentsInPlace)" true "LSSupportsOpeningDocumentsInPlace"
    expect "$(key "$app" CFBundleDocumentTypes:0:LSItemContentTypes:0)" public.audio "audio document types (Open in HoldFn)"
    expect "$(key "$app" CFBundleDocumentTypes:0:LSHandlerRank)" Alternate "document types' handler rank"
    expect "$(key "$app" BGTaskSchedulerPermittedIdentifiers:0)" "com.holdfn.HoldFn.finish.*" "BGTaskSchedulerPermittedIdentifiers"
    [[ -n "$(key "$app" NSMicrophoneUsageDescription)" ]] || { echo "✗ no NSMicrophoneUsageDescription" >&2; fail=1; }
    # HoldFn Link (Settings › Your Mac): without these, iOS refuses the Bonjour browse, the camera and the
    # pairing code's scheme, and App Review rejects a permission prompt with no purpose string.
    [[ -n "$(key "$app" NSLocalNetworkUsageDescription)" ]] || { echo "✗ no NSLocalNetworkUsageDescription" >&2; fail=1; }
    [[ -n "$(key "$app" NSCameraUsageDescription)" ]] || { echo "✗ no NSCameraUsageDescription" >&2; fail=1; }
    expect "$(key "$app" NSBonjourServices:0)" "_holdfn-link._tcp" "NSBonjourServices"
    expect "$(key "$app" CFBundleURLTypes:0:CFBundleURLSchemes:0)" holdfn "pairing code URL scheme"
    expect "$(key "$app" CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName)" HoldFn "app icon name"
    local car
    car="$(xcrun assetutil --info "$app/Assets.car" 2>/dev/null || echo '[]')"
    expect "$(jq '[.[] | select(.Name == "HoldFn" and .AssetType == "IconImageStack")] | length > 0' <<<"$car")" true "layered app icon in Assets.car"
    expect "$(jq '[.[] | select(.Name == "HoldFn" and .AssetType == "Icon Image" and .PixelWidth == 1024)] | length > 0 and all(.Opaque == true)' <<<"$car")" true "opaque 1024 px app icon in Assets.car"
    # The Call Lab only in --lab builds (§3.4): an App Store build never contains it.
    # A Swift literal of 15 bytes or less can live inside the code, so also a longer one.
    if [[ $LAB == 0 ]] && strings "$app/HoldFn" | grep -qE "Call Lab|Share Log and Audio"; then
        echo "✗ the Call Lab is in a build without --lab" >&2; fail=1
    fi
    # HoldFn's own requests are the cloud summaries, from one file (§7, acceptance 3 and 13); the
    # model downloads are FluidAudio's and swift-huggingface's. The widget extension carries neither
    # FluidAudio nor MLX (§8.1).
    local network
    network="$(grep -rl --include='*.swift' URLSession iOS | grep -vx iOS/Shared/Summary/CloudSummaryEngine.swift || true)"
    if [[ -n "$network" ]]; then
        echo "✗ URLSession outside Shared/Summary/CloudSummaryEngine.swift: $network" >&2; fail=1
    fi
    if strings "$widgets/HoldFnWidgets" | grep -qE "FluidAudio|MLXLMCommon|Cmlx"; then
        echo "✗ the widget extension links FluidAudio or MLX" >&2; fail=1
    fi
    # App Store Connect rejects intent and shortcut metadata that says "Siri" (ITMS-90626).
    if grep -rqi siri "$app/Metadata.appintents" "$widgets/Metadata.appintents" 2>/dev/null; then
        echo "✗ App Intents metadata mentions Siri (ITMS-90626)" >&2; fail=1
    fi
    for bundle in "$app" "$widgets"; do
        [[ -f "$bundle/PrivacyInfo.xcprivacy" ]] || { echo "✗ no PrivacyInfo.xcprivacy in ${bundle##*/}" >&2; fail=1; }
    done
    [[ $fail == 0 ]] || return 1
    echo "✓ archive checks passed: $(key "$app" CFBundleShortVersionString) ($BUILD_NUMBER)$([[ $LAB == 1 ]] && echo ', Call Lab')"
    # The summary model's packages make the app bigger (S-9): its size, for the record.
    echo "  app size: $(du -sh "$app" | cut -f1), binary $(du -sh "$app/HoldFn" | cut -f1)"
}

if [[ $DRY_RUN == 1 ]]; then
    "${ARCHIVE_CMD[@]}" CODE_SIGNING_ALLOWED=NO archive
    check_archive
    echo "Dry run: nothing signed or uploaded. Archive in $ARCHIVE"
    exit 0
fi

: "${ASC_KEY_PATH:?set ASC_KEY_PATH to the App Store Connect API key file (.p8)}"
: "${ASC_KEY_ID:?set ASC_KEY_ID to the API key ID}"
: "${ASC_ISSUER_ID:?set ASC_ISSUER_ID to the API key issuer ID}"
# Lets automatic signing create the profiles for the two App IDs and sign for distribution.
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$ASC_KEY_PATH"
      -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")

"${ARCHIVE_CMD[@]}" "${AUTH[@]}" archive
check_archive
# destination=upload in ExportOptions.plist: the export goes straight to App Store Connect.
# A lab build is marked for internal testing only: it never reaches external testers or the App Store.
OPTIONS=iOS/ExportOptions.plist
if [[ $LAB == 1 ]]; then
    OPTIONS="$OUT/ExportOptions-lab.plist"
    cp iOS/ExportOptions.plist "$OPTIONS"
    plutil -insert testFlightInternalTestingOnly -bool YES "$OPTIONS"
fi
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OPTIONS" \
    -exportPath "$OUT/export" "${AUTH[@]}"
echo "✓ Uploaded build $BUILD_NUMBER. It appears in TestFlight once App Store Connect has processed it."
