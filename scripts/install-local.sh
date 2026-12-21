#!/usr/bin/env bash
# Installs a release DMG on this Mac, so the owner checks the exact artifact that will ship:
# retires development copies of the Quick Look extensions, replaces /Applications/GLBLook.app
# with the app from the DMG, registers it, and proves the system now uses only that copy. The DMG
# is installed from a quarantined copy, so the first launch goes through Gatekeeper's check of a
# downloaded app, as it does for a user.
#
# Usage: scripts/install-local.sh [path-to-dmg]   (default: newest build/release/GLBLook-*.dmg)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

readonly INSTALLED_APP="/Applications/$APP_NAME.app"
readonly INSTALLED_PLUGINS_DIR="$INSTALLED_APP/Contents/PlugIns"
readonly LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
readonly QUIT_TIMEOUT_SECONDS="${GLBLOOK_QUIT_TIMEOUT:-15}"
# Includes the time to answer Gatekeeper's "downloaded from the Internet" prompt.
readonly REGISTRATION_TIMEOUT_SECONDS="${GLBLOOK_REGISTRATION_TIMEOUT:-90}"
readonly QUARANTINE_ATTRIBUTE="com.apple.quarantine"

# Set once created or attached; read by the EXIT trap.
QUARANTINED_COPY_DIR=""
MOUNT_POINT=""

# --- DMG ------------------------------------------------------------------------------------

newest_release_dmg() {
    local candidate newest=""
    for candidate in "$RELEASE_DIR/$APP_NAME"-*.dmg; do
        [[ -f "$candidate" ]] || continue
        if [[ -z "$newest" || "$candidate" -nt "$newest" ]]; then
            newest="$candidate"
        fi
    done
    [[ -n "$newest" ]] || die "no $APP_NAME-*.dmg in $RELEASE_DIR; run scripts/build-release.sh first"
    printf '%s\n' "$newest"
}

detach_dmg() {
    [[ -n "$MOUNT_POINT" ]] || return 0
    if ! hdiutil detach "$MOUNT_POINT" -quiet; then
        warn "detach of $MOUNT_POINT failed; forcing"
        hdiutil detach "$MOUNT_POINT" -force -quiet || warn "could not detach $MOUNT_POINT"
    fi
    rmdir "$MOUNT_POINT" 2>/dev/null || true
    MOUNT_POINT=""
}

cleanup() {
    detach_dmg
    if [[ -n "$QUARANTINED_COPY_DIR" ]]; then
        rm -rf "$QUARANTINED_COPY_DIR"
        QUARANTINED_COPY_DIR=""
    fi
}

# Copies the DMG and marks the copy as downloaded, as a browser marks what it saves.
make_quarantined_copy() {
    local dmg_path="$1" copy="$2"
    log "Quarantining a copy of $(basename "$dmg_path")"
    ditto "$dmg_path" "$copy"
    quarantine "$copy"
}

# Marks a path as downloaded. Value format: flags;hex timestamp;agent;event id.
quarantine() {
    xattr -w "$QUARANTINE_ATTRIBUTE" "0081;$(printf '%x' "$(date +%s)");install-local.sh;" "$1" \
        || die "cannot quarantine $1"
}

mount_dmg() {
    local dmg_path="$1"
    log "Validating the stapled ticket of $(basename "$dmg_path")"
    xcrun stapler validate "$dmg_path"

    MOUNT_POINT="$(mktemp -d "${TMPDIR:-/tmp}/glblook-dmg.XXXXXX")"
    log "Mounting read-only at $MOUNT_POINT"
    hdiutil attach "$dmg_path" -readonly -nobrowse -noautoopen -mountpoint "$MOUNT_POINT" -quiet
}

# --- retiring development copies ------------------------------------------------------------

# Prints every path registered for an extension id, one per line. -A lists all registered
# copies rather than only the one the system elected; -D includes disabled ones.
registered_extension_paths() {
    local extension_id="$1" listing
    listing="$(pluginkit -m -A -D -v -i "$extension_id")" || die "pluginkit failed for $extension_id"
    # Each line: "<election flag> <id>(<version>)<TAB><uuid><TAB><date><TAB><path>". With no
    # match pluginkit prints "(no matches)" without tabs, which cut -s drops.
    printf '%s\n' "$listing" | cut -s -f4 | sed '/^$/d'
}

retire_development_copies() {
    local extension_id paths path containing_app retired=0
    log "Retiring development copies of the extensions"
    for extension_id in "${EXTENSION_BUNDLE_IDS[@]}"; do
        paths="$(registered_extension_paths "$extension_id")"
        while IFS= read -r path; do
            [[ -n "$path" ]] || continue
            case "$path" in
                "$INSTALLED_PLUGINS_DIR"/*) continue ;;
            esac
            containing_app="${path%%/Contents/PlugIns/*}"
            printf '  retiring %s\n    at %s\n' "$extension_id" "$path"
            pluginkit -r "$path" || warn "pluginkit -r failed for $path"
            if [[ "$containing_app" != "$path" ]]; then
                printf '    unregistering %s\n' "$containing_app"
                "$LSREGISTER" -u "$containing_app" || warn "lsregister -u failed for $containing_app"
            fi
            retired=$((retired + 1))
        done <<<"$paths"
    done
    # A failed retirement is not fatal here: the final assertion fails if any copy survives.
    log "Retired $retired development registration(s)"
}

# --- replacing the installed app ------------------------------------------------------------

# "is running" does not launch the app; it errors when LaunchServices does not know the id at
# all, which means it cannot be running either.
app_is_running() {
    local answer
    answer="$(osascript -e "application id \"$APP_BUNDLE_ID\" is running" 2>/dev/null)" || return 1
    [[ "$answer" == "true" ]]
}

quit_running_app() {
    local deadline
    app_is_running || return 0
    log "Quitting the running $APP_NAME"
    osascript -e "quit app id \"$APP_BUNDLE_ID\""
    deadline=$((SECONDS + QUIT_TIMEOUT_SECONDS))
    while app_is_running; do
        ((SECONDS < deadline)) || die "$APP_NAME did not quit within ${QUIT_TIMEOUT_SECONDS}s"
        sleep 1
    done
}

install_app_from() {
    local source_app="$1" installed_id source_id
    [[ -d "$source_app" ]] || die "the DMG has no $APP_NAME.app"
    source_id="$(bundle_identifier "$source_app")"
    [[ "$source_id" == "$APP_BUNDLE_ID" ]] || die "the DMG's app is $source_id, not $APP_BUNDLE_ID"

    if [[ -e "$INSTALLED_APP" ]]; then
        installed_id="$(bundle_identifier "$INSTALLED_APP")"
        [[ "$installed_id" == "$APP_BUNDLE_ID" ]] \
            || die "$INSTALLED_APP is $installed_id, not $APP_BUNDLE_ID; refusing to delete it"
        log "Removing the previous $INSTALLED_APP"
        rm -rf "$INSTALLED_APP"
    fi
    log "Copying $APP_NAME.app to /Applications"
    ditto "$source_app" "$INSTALLED_APP"
    # Gatekeeper's first-launch check reads the bundle's own attribute; set it rather than rely on
    # it surviving the mounted volume and ditto. Without it the check this install exists for is skipped.
    quarantine "$INSTALLED_APP"
    xattr -p "$QUARANTINE_ATTRIBUTE" "$INSTALLED_APP" >/dev/null 2>&1 \
        || die "$INSTALLED_APP is not quarantined; the first launch would skip Gatekeeper's check"
}

# --- registration ---------------------------------------------------------------------------

# True when the extension id has at least one registration inside the installed app.
extension_registered_in_installed_app() {
    local paths path
    paths="$(registered_extension_paths "$1")" || exit 1
    while IFS= read -r path; do
        case "$path" in
            "$INSTALLED_PLUGINS_DIR"/*) return 0 ;;
        esac
    done <<<"$paths"
    return 1
}

all_extensions_registered() {
    local extension_id
    for extension_id in "${EXTENSION_BUNDLE_IDS[@]}"; do
        extension_registered_in_installed_app "$extension_id" || return 1
    done
}

register_installed_app() {
    local deadline
    log "Launching $INSTALLED_APP once to register its extensions"
    printf '  If macOS asks whether to open an app downloaded from the Internet, choose Open.\n'
    open -a "$INSTALLED_APP"
    deadline=$((SECONDS + REGISTRATION_TIMEOUT_SECONDS))
    until all_extensions_registered; do
        ((SECONDS < deadline)) \
            || die "the extensions did not register from $INSTALLED_APP within ${REGISTRATION_TIMEOUT_SECONDS}s"
        sleep 1
    done
    log "Resetting Quick Look"
    qlmanage -r
    qlmanage -r cache
    restart_thumbnail_agent
}

# A running ThumbnailsAgent keeps the thumbnail handler it chose before the install (seen
# 2026-12-21: Apple's SceneKit thumbnailer kept .glb until the agent restarted). launchd
# restarts it on the next thumbnail request.
restart_thumbnail_agent() {
    log "Restarting the Quick Look thumbnail agent"
    killall com.apple.quicklook.ThumbnailsAgent 2>/dev/null || printf '  (it was not running)\n'
}

# The check must exercise the shipped build: exactly one registration per extension, inside
# /Applications/GLBLook.app.
assert_only_installed_extensions() {
    local extension_id paths count
    for extension_id in "${EXTENSION_BUNDLE_IDS[@]}"; do
        paths="$(registered_extension_paths "$extension_id")"
        count="$(printf '%s\n' "$paths" | sed '/^$/d' | wc -l | tr -d ' ')"
        if [[ "$count" -ne 1 ]]; then
            printf '%s\n' "$paths" >&2
            die "$extension_id has $count registrations (above), expected exactly 1 in $INSTALLED_PLUGINS_DIR"
        fi
        case "$paths" in
            "$INSTALLED_PLUGINS_DIR"/*) ;;
            *) die "$extension_id is registered at $paths, not inside $INSTALLED_PLUGINS_DIR" ;;
        esac
        printf '  %s -> %s\n' "$extension_id" "$paths"
    done
    log "Both extensions resolve to the installed release build only"
}

print_manual_checks() {
    cat <<CHECKS

Now check by hand:
  1. In Finder, select a .glb file and press Space: the model previews.
  2. Finder icon view shows 3D thumbnails for .glb files.
  3. System Settings > General > Login Items > Extensions > By App lists $APP_NAME with two
     Quick Look extensions.
CHECKS
}

main() {
    local dmg_path quarantined_dmg
    [[ $# -le 1 ]] || die "usage: scripts/install-local.sh [path-to-dmg]"
    require_tools xcrun hdiutil pluginkit osascript ditto open qlmanage xattr "$LSREGISTER" "$PLIST_BUDDY"

    if [[ $# -eq 1 ]]; then
        dmg_path="$1"
        [[ -f "$dmg_path" ]] || die "no such DMG: $dmg_path"
    else
        dmg_path="$(newest_release_dmg)"
    fi
    log "Installing from $dmg_path"

    trap cleanup EXIT
    # Turn Ctrl-C and kill into a normal exit so the EXIT trap detaches and removes the copy.
    trap 'exit 130' INT
    trap 'exit 143' TERM

    QUARANTINED_COPY_DIR="$(mktemp -d "${TMPDIR:-/tmp}/glblook-download.XXXXXX")"
    quarantined_dmg="$QUARANTINED_COPY_DIR/$(basename "$dmg_path")"
    make_quarantined_copy "$dmg_path" "$quarantined_dmg"
    mount_dmg "$quarantined_dmg"
    retire_development_copies
    quit_running_app
    install_app_from "$MOUNT_POINT/$APP_NAME.app"
    register_installed_app
    assert_only_installed_extensions
    print_manual_checks
}

main "$@"
