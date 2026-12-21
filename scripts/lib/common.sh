# shellcheck shell=bash
# Shared constants and helpers for the release scripts (build-release.sh, install-local.sh,
# publish.sh). Sourced, never executed. Written for bash 3.2 as well as current bash: no
# mapfile, no associative arrays, no expansion of possibly-empty arrays under `set -u`.
#
# bash clears `set -e` inside $(...) (bash < 4.4, or without inherit_errexit), so a helper that
# runs inside a command substitution checks each step itself (`|| exit 1`, `|| die`).

# The constants are consumed by the scripts that source this file.
# shellcheck disable=SC2034

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly REPO_ROOT

readonly APP_NAME="GLBLook"
readonly APP_BUNDLE_ID="com.uptospeed.glblook"
EXTENSION_BUNDLE_IDS=("com.uptospeed.glblook.preview" "com.uptospeed.glblook.thumbnail")

readonly RELEASE_DIR="$REPO_ROOT/build/release"
readonly EXPORTED_APP="$RELEASE_DIR/export/$APP_NAME.app"

readonly PLIST_BUDDY="/usr/libexec/PlistBuddy"

log() {
    printf '==> %s\n' "$*"
}

warn() {
    printf 'warning: %s\n' "$*" >&2
}

die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

# Fails unless every named command is on PATH (or is an absolute path that is executable).
require_tools() {
    local tool
    for tool in "$@"; do
        command -v "$tool" >/dev/null 2>&1 || die "required tool not found: $tool"
    done
}

# A release is built from, and published for, a commit: no modified, staged or untracked files.
require_clean_tree() {
    local changes
    changes="$(git -C "$REPO_ROOT" status --porcelain)"
    if [[ -n "$changes" ]]; then
        printf '%s\n' "$changes" >&2
        die "the git tree is dirty; commit or remove the changes above first"
    fi
}

head_commit() {
    git -C "$REPO_ROOT" rev-parse HEAD
}

# Prints the value of a top-level key of a plist. PlistBuddy, not plutil: plutil treats the
# dots in keys such as com.apple.security.app-sandbox as a key path.
plist_value() {
    local plist="$1" key="$2"
    "$PLIST_BUDDY" -c "Print :$key" "$plist" 2>/dev/null \
        || die "cannot read '$key' from $plist"
}

bundle_info_plist() {
    printf '%s/Contents/Info.plist\n' "$1"
}

bundle_identifier() {
    plist_value "$(bundle_info_plist "$1")" CFBundleIdentifier
}

# Marketing version (CFBundleShortVersionString), validated because it names files and the tag.
app_version() {
    local version
    version="$(plist_value "$(bundle_info_plist "$1")" CFBundleShortVersionString)" || exit 1
    [[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ ]] \
        || die "CFBundleShortVersionString '$version' in $1 is not a dotted number"
    printf '%s\n' "$version"
}

app_build_number() {
    local build
    build="$(plist_value "$(bundle_info_plist "$1")" CFBundleVersion)" || exit 1
    [[ "$build" =~ ^[0-9]+(\.[0-9]+)*$ ]] \
        || die "CFBundleVersion '$build' in $1 is not a dotted number"
    printf '%s\n' "$build"
}

release_dmg_path() {
    printf '%s/%s-%s.dmg\n' "$RELEASE_DIR" "$APP_NAME" "$1"
}

release_checksum_path() {
    printf '%s.sha256\n' "$(release_dmg_path "$1")"
}

# The commit a release DMG was built from, so publish.sh can refuse to tag a different one.
release_commit_stamp_path() {
    printf '%s.commit\n' "$(release_dmg_path "$1")"
}

sha256_of() {
    local digest_line
    digest_line="$(shasum -a 256 "$1")" || die "cannot hash $1"
    printf '%s\n' "${digest_line%% *}"
}
