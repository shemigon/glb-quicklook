#!/usr/bin/env bash
# Builds the GLBLook release from the current commit: archive, Developer ID export, gate the
# signed build, notarize and staple the app, package it in a DMG, sign + notarize + staple the DMG,
# then gate both with Gatekeeper.
#
# Usage: scripts/build-release.sh
# Output: build/release/GLBLook-<version>.dmg, .dmg.sha256 and .dmg.commit
#
# Stops on the first failure. Never reads a version from anywhere but the built app.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

readonly SIGNING_IDENTITY="Developer ID Application: Up To Speed LLC (Q5V98LU36X)"
readonly TEAM_ID="Q5V98LU36X"
readonly NOTARY_PROFILE="uptospeed-notary"
# notarytool --wait deadline; Apple usually answers in minutes, rarely in more than half an hour.
readonly NOTARY_TIMEOUT="${GLBLOOK_NOTARY_TIMEOUT:-45m}"

readonly SCHEME="$APP_NAME"
readonly CONFIGURATION="Release"
readonly XCODE_PROJECT="$REPO_ROOT/$APP_NAME.xcodeproj"
readonly PACKAGE_RESOLVED_SOURCE="$REPO_ROOT/Packages/GLBKit/Package.resolved"
readonly PACKAGE_RESOLVED_TARGET="$XCODE_PROJECT/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
# Gitignored override that Config/Base.xcconfig includes; a release must not depend on it.
readonly LOCAL_XCCONFIG="$REPO_ROOT/Config/Local.xcconfig"
readonly EXPORT_OPTIONS_PLIST="$REPO_ROOT/build/ExportOptions.plist"
readonly DERIVED_DATA_DIR="$REPO_ROOT/build/DerivedData-release"

readonly ARCHIVE_PATH="$RELEASE_DIR/$APP_NAME.xcarchive"
readonly EXPORT_DIR="$RELEASE_DIR/export"
readonly NOTARY_WORK_DIR="$RELEASE_DIR/notary"
readonly DMG_STAGING_DIR="$RELEASE_DIR/dmg-staging"

# Entitlement keys no shipped bundle may carry (exact key, or prefix ending in a dot).
readonly FORBIDDEN_ENTITLEMENT="com.apple.security.get-task-allow"
FORBIDDEN_ENTITLEMENT_PREFIXES=("com.apple.security.network." "com.apple.security.temporary-exception.")
readonly REQUIRED_ENTITLEMENT="com.apple.security.app-sandbox"

# MIT and Apache-2.0 require their text to ship with the binaries: in the app and beside it in the DMG.
BUNDLED_NOTICE_FILES=("LICENSE" "THIRD-PARTY-NOTICES.md")
# The archive builds for generic/platform=macOS with Xcode's default ARCHS, which is universal.
REQUIRED_ARCHS=("arm64" "x86_64")
readonly EMBEDDED_FRAMEWORK="GLTFKit2"

# --- 1. source ------------------------------------------------------------------------------

check_source_commit() {
    require_clean_tree
    # Local.xcconfig can change the version, team or bundle ids while the tree looks clean.
    [[ ! -e "$LOCAL_XCCONFIG" ]] \
        || die "$LOCAL_XCCONFIG exists; move it aside, a release is built from the commit alone"
    log "Building from commit $(head_commit)"
}

# --- 2. project and packages ----------------------------------------------------------------

generate_project() {
    [[ -f "$REPO_ROOT/project.yml" ]] || die "project.yml not found in $REPO_ROOT"
    [[ -f "$PACKAGE_RESOLVED_SOURCE" ]] || die "committed package resolution not found: $PACKAGE_RESOLVED_SOURCE"

    log "Generating $APP_NAME.xcodeproj"
    (cd "$REPO_ROOT" && xcodegen generate)
    [[ -d "$XCODE_PROJECT" ]] || die "xcodegen did not produce $XCODE_PROJECT"
    # xcodegen writes the Info.plist and entitlements files named in project.yml into the tree;
    # if one of them is new or differs from the commit, the build would not match the commit.
    require_clean_tree

    # xcodebuild -disableAutomaticPackageResolution resolves only from the workspace's
    # Package.resolved, so the committed pins are copied to where Xcode looks for them.
    mkdir -p "$(dirname "$PACKAGE_RESOLVED_TARGET")"
    cp "$PACKAGE_RESOLVED_SOURCE" "$PACKAGE_RESOLVED_TARGET"
    log "Pinned packages from Packages/GLBKit/Package.resolved"
}

# --- 3. archive and export ------------------------------------------------------------------

# Removes the outputs of a previous run so no stale app, zip or DMG staging can be picked up.
# Earlier versions' DMGs stay; this version's DMG is overwritten by hdiutil -ov.
reset_release_outputs() {
    rm -rf "$ARCHIVE_PATH" "$EXPORT_DIR" "$NOTARY_WORK_DIR" "$DMG_STAGING_DIR"
    mkdir -p "$RELEASE_DIR" "$NOTARY_WORK_DIR"
}

write_export_options() {
    mkdir -p "$(dirname "$EXPORT_OPTIONS_PLIST")"
    cat >"$EXPORT_OPTIONS_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key>
    <string>developer-id</string>
    <key>signingStyle</key>
    <string>manual</string>
    <key>teamID</key>
    <string>$TEAM_ID</string>
</dict>
</plist>
PLIST
    plutil -lint "$EXPORT_OPTIONS_PLIST" >/dev/null || die "generated $EXPORT_OPTIONS_PLIST is not a valid plist"
}

archive_app() {
    log "Archiving $SCHEME ($CONFIGURATION)"
    xcodebuild clean archive \
        -project "$XCODE_PROJECT" \
        -scheme "$SCHEME" \
        -configuration "$CONFIGURATION" \
        -destination "generic/platform=macOS" \
        -derivedDataPath "$DERIVED_DATA_DIR" \
        -archivePath "$ARCHIVE_PATH" \
        -disableAutomaticPackageResolution
    [[ -d "$ARCHIVE_PATH/Products/Applications/$APP_NAME.app" ]] \
        || die "archive has no $APP_NAME.app: $ARCHIVE_PATH"
}

export_app() {
    log "Exporting with Developer ID signing"
    xcodebuild -exportArchive \
        -archivePath "$ARCHIVE_PATH" \
        -exportPath "$EXPORT_DIR" \
        -exportOptionsPlist "$EXPORT_OPTIONS_PLIST"
    [[ -d "$EXPORTED_APP" ]] || die "export produced no app at $EXPORTED_APP"
}

# --- 5, 8. notarization ---------------------------------------------------------------------

# Prints one top-level field of notarytool's JSON output, or nothing when it is absent.
notary_json_field() {
    local json_file="$1" field="$2"
    plutil -extract "$field" raw -o - "$json_file" 2>/dev/null || true
}

# Submits a file, waits up to NOTARY_TIMEOUT, and fails unless Apple answers Accepted.
notarize() {
    local artifact="$1"
    local name result_json submit_log submit_exit=0 submission_id status
    name="$(basename "$artifact")"
    result_json="$NOTARY_WORK_DIR/$name.submit.json"
    submit_log="$NOTARY_WORK_DIR/$name.submit.log"

    log "Notarizing $name (waiting up to $NOTARY_TIMEOUT)"
    xcrun notarytool submit "$artifact" \
        --keychain-profile "$NOTARY_PROFILE" \
        --wait --timeout "$NOTARY_TIMEOUT" \
        --output-format json >"$result_json" 2>"$submit_log" || submit_exit=$?

    submission_id="$(notary_json_field "$result_json" id)"
    if [[ -z "$submission_id" ]]; then
        cat "$result_json" "$submit_log" >&2
        if grep -qiE 'keychain|profile|credential|unauthori[sz]ed|authenticat|HTTP status code: 40[13]' \
            "$result_json" "$submit_log"; then
            die "notarytool could not authenticate; run: xcrun notarytool store-credentials $NOTARY_PROFILE"
        fi
        die "notarytool submit failed (exit $submit_exit) before Apple assigned a submission id"
    fi

    status="$(notary_json_field "$result_json" status)"
    if [[ "$status" != "Accepted" ]]; then
        warn "notarization of $name ended as '${status:-unknown}' (submission $submission_id); log follows"
        xcrun notarytool log "$submission_id" --keychain-profile "$NOTARY_PROFILE" >&2 \
            || warn "could not fetch the notarization log for $submission_id"
        die "notarization of $name was not accepted"
    fi
    log "$name accepted (submission $submission_id)"
}

notarize_app() {
    local zip_path="$NOTARY_WORK_DIR/$APP_NAME.zip"
    ditto -c -k --keepParent "$EXPORTED_APP" "$zip_path"
    notarize "$zip_path"
    # The zip holds the unstapled app; remove it so it cannot be mistaken for a deliverable.
    rm -f "$zip_path"
}

# --- 6, 8. stapling -------------------------------------------------------------------------

staple() {
    local target="$1"
    log "Stapling $(basename "$target")"
    xcrun stapler staple "$target"
    xcrun stapler validate "$target"
}

# --- 7, 8. DMG ------------------------------------------------------------------------------

build_dmg() {
    local dmg_path="$1" file
    log "Building $(basename "$dmg_path")"
    rm -rf "$DMG_STAGING_DIR"
    mkdir -p "$DMG_STAGING_DIR"
    ditto "$EXPORTED_APP" "$DMG_STAGING_DIR/$APP_NAME.app"
    ln -s /Applications "$DMG_STAGING_DIR/Applications"
    for file in "${BUNDLED_NOTICE_FILES[@]}"; do
        ditto "$EXPORTED_APP/Contents/Resources/$file" "$DMG_STAGING_DIR/$file"
    done
    hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_STAGING_DIR" -ov -format UDZO "$dmg_path"
    rm -rf "$DMG_STAGING_DIR"
    [[ -f "$dmg_path" ]] || die "hdiutil did not produce $dmg_path"
}

sign_dmg() {
    local dmg_path="$1"
    log "Signing $(basename "$dmg_path")"
    codesign --sign "$SIGNING_IDENTITY" --timestamp "$dmg_path"
    codesign --verify --verbose=2 "$dmg_path"
}

# --- 4, 9. gates ----------------------------------------------------------------------------

# Prints the path of the appex in the app's PlugIns whose CFBundleIdentifier is the given id.
find_extension_bundle() {
    local app="$1" wanted_id="$2" appex appex_id
    for appex in "$app"/Contents/PlugIns/*.appex; do
        [[ -d "$appex" ]] || continue
        appex_id="$(bundle_identifier "$appex")" || exit 1
        if [[ "$appex_id" == "$wanted_id" ]]; then
            printf '%s\n' "$appex"
            return 0
        fi
    done
    die "no extension with bundle id $wanted_id in $app/Contents/PlugIns"
}

gate_signature() {
    log "Gate: codesign --verify --deep --strict"
    codesign --verify --deep --strict --verbose=2 "$EXPORTED_APP"
}

# Runs an spctl assessment and requires Gatekeeper to report a notarized Developer ID source.
gate_gatekeeper() {
    local label="$1" output
    shift
    log "Gate: Gatekeeper assessment of $label"
    output="$("$@" 2>&1)" || {
        printf '%s\n' "$output" >&2
        die "Gatekeeper rejected $label"
    }
    printf '%s\n' "$output"
    [[ "$output" == *"Notarized Developer ID"* ]] \
        || die "Gatekeeper did not report 'Notarized Developer ID' for $label"
}

# Prints a bundle's entitlement keys, one per line (empty when it has none).
entitlement_keys() {
    local entitlements_plist="$1"
    plutil -convert xml1 -o - "$entitlements_plist" \
        | sed -n 's|^[[:space:]]*<key>\(.*\)</key>[[:space:]]*$|\1|p'
}

gate_entitlements() {
    local bundle="$1" name entitlements_plist keys key prefix sandbox
    name="$(basename "$bundle")"
    entitlements_plist="$NOTARY_WORK_DIR/$name.entitlements.plist"
    log "Gate: entitlements of $name"
    codesign -d --entitlements - --xml "$bundle" >"$entitlements_plist" \
        || die "cannot read the entitlements of $name"
    [[ -s "$entitlements_plist" ]] || die "$name is signed without entitlements (no $REQUIRED_ENTITLEMENT)"
    plutil -convert xml1 -o - "$entitlements_plist"

    keys="$(entitlement_keys "$entitlements_plist")" || die "cannot parse the entitlements of $name"
    while IFS= read -r key; do
        [[ "$key" != "$FORBIDDEN_ENTITLEMENT" ]] || die "$name carries $key"
        for prefix in "${FORBIDDEN_ENTITLEMENT_PREFIXES[@]}"; do
            [[ "$key" != "$prefix"* ]] || die "$name carries $key"
        done
    done <<<"$keys"

    sandbox="$("$PLIST_BUDDY" -c "Print :$REQUIRED_ENTITLEMENT" "$entitlements_plist" 2>/dev/null || true)"
    [[ "$sandbox" == "true" ]] || die "$name lacks $REQUIRED_ENTITLEMENT = true"
}

gate_hardened_runtime() {
    local bundle="$1" details
    # codesign reports e.g. "CodeDirectory v=20500 size=... flags=0x10000(runtime) hashes=..."
    local runtime_flag_pattern='flags=0x[0-9a-f]+\([^)]*runtime'
    log "Gate: hardened runtime on $(basename "$bundle")"
    details="$(codesign -d --verbose "$bundle" 2>&1)" || die "cannot read the signature of $bundle"
    [[ "$details" =~ $runtime_flag_pattern ]] \
        || die "$(basename "$bundle") is not signed with the hardened runtime"
}

bundle_executable() {
    local bundle="$1" name
    name="$(plist_value "$(bundle_info_plist "$bundle")" CFBundleExecutable)" || exit 1
    printf '%s/Contents/MacOS/%s\n' "$bundle" "$name"
}

gate_architectures() {
    local binary="$1" archs arch
    log "Gate: architectures of $(basename "$binary")"
    archs="$(lipo -archs "$binary")" || die "cannot read the architectures of $binary"
    for arch in "${REQUIRED_ARCHS[@]}"; do
        [[ " $archs " == *" $arch "* ]] || die "$(basename "$binary") lacks $arch (has: $archs)"
    done
}

gate_bundled_notices() {
    local file resources="$EXPORTED_APP/Contents/Resources"
    log "Gate: licence texts in $APP_NAME.app"
    for file in "${BUNDLED_NOTICE_FILES[@]}"; do
        [[ -s "$resources/$file" ]] || die "$APP_NAME.app has no $file in Contents/Resources"
    done
}

# Everything checkable on the exported app, run before the notarization waits so a bad build
# fails in seconds rather than after them.
run_build_gates() {
    local bundles extension_id bundle executable
    gate_signature
    gate_bundled_notices

    bundles=("$EXPORTED_APP")
    for extension_id in "${EXTENSION_BUNDLE_IDS[@]}"; do
        bundle="$(find_extension_bundle "$EXPORTED_APP" "$extension_id")"
        bundles+=("$bundle")
    done
    for bundle in "${bundles[@]}"; do
        gate_entitlements "$bundle"
        gate_hardened_runtime "$bundle"
        executable="$(bundle_executable "$bundle")"
        gate_architectures "$executable"
    done
    gate_architectures "$EXPORTED_APP/Contents/Frameworks/$EMBEDDED_FRAMEWORK.framework/$EMBEDDED_FRAMEWORK"
}

# Needs the stapled app and DMG, so it runs last.
run_gatekeeper_gates() {
    local dmg_path="$1"
    gate_gatekeeper "$APP_NAME.app" spctl -a -t exec -vv "$EXPORTED_APP"
    gate_gatekeeper "$(basename "$dmg_path")" \
        spctl -a -t open --context context:primary-signature -vv "$dmg_path"
}

# --- 10. checksum ---------------------------------------------------------------------------

write_checksum_and_stamp() {
    local version="$1" commit="$2" dmg_path
    dmg_path="$(release_dmg_path "$version")"
    # Run in the release dir so the .sha256 names the file only, as `shasum -c` expects next to it.
    (cd "$RELEASE_DIR" && shasum -a 256 "$(basename "$dmg_path")") >"$(release_checksum_path "$version")"
    printf '%s\n' "$commit" >"$(release_commit_stamp_path "$version")"
}

main() {
    local commit version build dmg_path
    [[ $# -eq 0 ]] || die "usage: scripts/build-release.sh (no arguments)"
    require_tools git xcodegen xcodebuild xcrun ditto hdiutil codesign spctl lipo shasum plutil "$PLIST_BUDDY"

    check_source_commit
    commit="$(head_commit)"
    generate_project
    reset_release_outputs
    write_export_options
    archive_app
    export_app

    version="$(app_version "$EXPORTED_APP")"
    build="$(app_build_number "$EXPORTED_APP")"
    dmg_path="$(release_dmg_path "$version")"
    log "Version $version (build $build)"
    run_build_gates

    notarize_app
    staple "$EXPORTED_APP"

    build_dmg "$dmg_path"
    sign_dmg "$dmg_path"
    notarize "$dmg_path"
    staple "$dmg_path"

    run_gatekeeper_gates "$dmg_path"
    write_checksum_and_stamp "$version" "$commit"

    printf '\nRelease built\n'
    printf '  dmg:     %s\n' "$dmg_path"
    printf '  version: %s\n' "$version"
    printf '  build:   %s\n' "$build"
    printf '  sha256:  %s\n' "$(sha256_of "$dmg_path")"
    printf '  commit:  %s\n' "$commit"
}

main "$@"
