#!/usr/bin/env bash
# Publishes a built release: makes the GitHub repository public, tags HEAD, creates the GitHub
# release with the DMG and its checksum, and verifies the uploaded DMG byte for byte.
#
# Usage: scripts/publish.sh --confirm
#
# Every refusal check runs before the first change on GitHub. Run scripts/build-release.sh on
# the same commit first.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=lib/common.sh
source "$SCRIPT_DIR/lib/common.sh"

readonly GITHUB_REPO="shemigon/glb-quicklook"
readonly REPO_DESCRIPTION="Native macOS Quick Look preview and Finder thumbnails for glTF 3D models (.glb, .gltf). Offline, Draco, animations."
REPO_TOPICS=(quicklook quick-look quicklook-extension glb gltf gltf-viewer glb-viewer macos finder
    3d-viewer realitykit swift draco)

# Secret scan of the full history. File names ever committed (ERE):
readonly SECRET_FILE_NAME_PATTERN='\.p8$|\.p12$|\.pem$|\.key$|\.mobileprovision$|\.provisionprofile$|(^|/)\.env|Local\.xcconfig$|AuthKey_'
# Content of every diff (ERE). Each pattern is written so that it does not match its own text,
# because this file is part of the scanned history.
SECRET_CONTENT_PATTERNS=(
    '-----BEGIN [A-Z ]*PRIVATE KEY-----'
    'AKIA[0-9A-Z]{16}'
    'gh[pousr]_[A-Za-z0-9]{36,}'
    'github_pat_[A-Za-z0-9_]{20,}'
    'xox[baprs]-[A-Za-z0-9-]+'
    'sk-[A-Za-z0-9]{20,}'
    # A certificate exported from a .p12 by `openssl pkcs12` carries its bag attributes
    # (localKeyID, then hex) next to the BEGIN CERTIFICATE line; a public certificate does not.
    'localKeyID: [0-9A-F ]{8,}'
    # Apple app-specific password: four groups of four lowercase letters, not inside a longer
    # kebab-case word.
    '(^|[^a-z-])[a-z]{4}-[a-z]{4}-[a-z]{4}-[a-z]{4}([^a-z-]|$)'
)

# Set by the EXIT trap's owner; removed on every exit path.
WORK_DIR=""

cleanup() {
    [[ -z "$WORK_DIR" ]] || rm -rf "$WORK_DIR"
}

# --- arguments ------------------------------------------------------------------------------

require_confirmation() {
    if [[ $# -ne 1 || "$1" != "--confirm" ]]; then
        die "publishing makes $GITHUB_REPO public and creates a release; that is the owner's explicit decision. Re-run as: scripts/publish.sh --confirm"
    fi
}

# --- 1. preconditions -----------------------------------------------------------------------

require_head_pushed() {
    local upstream head upstream_commit
    log "Fetching origin"
    git -C "$REPO_ROOT" fetch --quiet --tags origin
    upstream="$(git -C "$REPO_ROOT" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)" \
        || die "the current branch has no upstream; push it to origin first"
    [[ "$upstream" == origin/* ]] || die "the upstream is $upstream, not a branch on origin"
    head="$(head_commit)"
    upstream_commit="$(git -C "$REPO_ROOT" rev-parse '@{u}')"
    # Equal commits rule out both "ahead" (unpushed work) and "behind" (stale checkout).
    [[ "$head" == "$upstream_commit" ]] \
        || die "HEAD ($head) is not $upstream ($upstream_commit); push or pull first"
}

# Fails unless the DMG, its .sha256 and its commit stamp exist and agree with each other and HEAD.
require_release_artifacts() {
    local version="$1" dmg_path checksum_path stamp_path recorded_line recorded_sha recorded_name
    local actual_sha built_commit
    dmg_path="$(release_dmg_path "$version")"
    checksum_path="$(release_checksum_path "$version")"
    stamp_path="$(release_commit_stamp_path "$version")"
    [[ -f "$dmg_path" ]] || die "missing $dmg_path; run scripts/build-release.sh"
    [[ -f "$checksum_path" ]] || die "missing $checksum_path; run scripts/build-release.sh"
    [[ -f "$stamp_path" ]] || die "missing $stamp_path; run scripts/build-release.sh"

    built_commit="$(<"$stamp_path")"
    [[ "$built_commit" == "$(head_commit)" ]] \
        || die "the DMG was built from $built_commit, not HEAD; rebuild on this commit"

    recorded_line="$(<"$checksum_path")"
    recorded_sha="${recorded_line%% *}"
    recorded_name="${recorded_line##* }"
    [[ "$recorded_name" == "$(basename "$dmg_path")" ]] \
        || die "$checksum_path names '$recorded_name', expected $(basename "$dmg_path")"
    actual_sha="$(sha256_of "$dmg_path")"
    [[ "$actual_sha" == "$recorded_sha" ]] \
        || die "$(basename "$dmg_path") hashes to $actual_sha but $checksum_path records $recorded_sha"
    log "$(basename "$dmg_path") matches its .sha256 ($actual_sha)"
}

# The tag must be absent or already on HEAD (local tags include origin's after the fetch).
require_tag_usable() {
    local tag="$1" tagged_commit
    if git -C "$REPO_ROOT" rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
        tagged_commit="$(git -C "$REPO_ROOT" rev-parse "refs/tags/$tag^{commit}")"
        [[ "$tagged_commit" == "$(head_commit)" ]] \
            || die "tag $tag already exists on $tagged_commit, not on HEAD"
    fi
}

require_release_absent() {
    local tag="$1"
    if gh release view "$tag" --repo "$GITHUB_REPO" --json tagName >/dev/null 2>&1; then
        die "release $tag already exists on $GITHUB_REPO"
    fi
}

# --- 2. secret scan -------------------------------------------------------------------------

# Prints the lines of stdin that match an ERE; no match is not an error, a grep failure is.
matching_lines() {
    local pattern="$1" grep_exit=0
    grep -E -e "$pattern" || grep_exit=$?
    ((grep_exit <= 1)) || die "grep failed (exit $grep_exit) on pattern: $pattern"
}

# Prints "<commit> <line>" for every diff line in history that matches the pattern.
content_hits() {
    local pattern="$1" commits commit lines line
    # -G selects the commits whose diff adds or removes a matching line.
    commits="$(git -C "$REPO_ROOT" log --all --no-color --format=%H -G"$pattern")" || exit 1
    while IFS= read -r commit; do
        [[ -n "$commit" ]] || continue
        lines="$(git -C "$REPO_ROOT" show --no-color --format= "$commit" | matching_lines "$pattern")" || exit 1
        while IFS= read -r line; do
            [[ -z "$line" ]] || printf '%s %s\n' "${commit:0:12}" "$line"
        done <<<"$lines"
    done <<<"$commits"
}

scan_history_for_secrets() {
    local file_names name_hits pattern hits found=0
    log "Scanning the full history for secrets"

    # --no-renames lists both sides of a rename, so a renamed-away key file is still seen.
    file_names="$(git -C "$REPO_ROOT" log --all --no-renames --name-only --pretty=format:)"
    name_hits="$(printf '%s\n' "$file_names" | sort -u | matching_lines "$SECRET_FILE_NAME_PATTERN")"
    if [[ -n "$name_hits" ]]; then
        printf 'Committed files with secret-like names:\n%s\n' "$name_hits" >&2
        found=1
    fi

    for pattern in "${SECRET_CONTENT_PATTERNS[@]}"; do
        hits="$(content_hits "$pattern")"
        if [[ -n "$hits" ]]; then
            printf 'History content matching %s:\n%s\n' "$pattern" "$hits" >&2
            found=1
        fi
    done

    ((found == 0)) || die "possible secrets in the history (above); clean the history before publishing"
    log "No secrets found"
}

# --- 3. repository settings -----------------------------------------------------------------

make_repository_public() {
    local visibility topic_args topic
    visibility="$(gh repo view "$GITHUB_REPO" --json visibility --jq .visibility)"
    if [[ "$visibility" != "PUBLIC" ]]; then
        log "Making $GITHUB_REPO public"
        gh repo edit "$GITHUB_REPO" --visibility public --accept-visibility-change-consequences
    fi

    topic_args=()
    for topic in "${REPO_TOPICS[@]}"; do
        topic_args+=(--add-topic "$topic")
    done
    log "Setting the description and topics"
    gh repo edit "$GITHUB_REPO" --description "$REPO_DESCRIPTION" "${topic_args[@]}"
}

# --- 4. tag ---------------------------------------------------------------------------------

tag_and_push() {
    local tag="$1" version="$2"
    if ! git -C "$REPO_ROOT" rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
        log "Tagging HEAD as $tag"
        git -C "$REPO_ROOT" tag -a "$tag" -m "$APP_NAME $version" HEAD
    fi
    log "Pushing $tag"
    git -C "$REPO_ROOT" push origin "refs/tags/$tag"
}

# --- 5. release -----------------------------------------------------------------------------

write_release_notes() {
    local notes_path="$1" version="$2" sha="$3" minimum_macos="$4"
    local dmg_name="$APP_NAME-$version.dmg"
    # Indented code blocks, not backtick fences: backticks would run inside this heredoc.
    cat >"$notes_path" <<NOTES
Native macOS Quick Look preview and Finder thumbnails for glTF 3D models (.glb, .gltf).

Requires macOS $minimum_macos or later.

SHA-256 of $dmg_name:

    $sha

Verify the download before opening it:

    shasum -a 256 -c $dmg_name.sha256
    spctl -a -t open --context context:primary-signature -vv $dmg_name
    xcrun stapler validate $dmg_name
NOTES
}

create_release() {
    local tag="$1" version="$2" sha="$3" minimum_macos="$4" notes_path
    notes_path="$WORK_DIR/release-notes.md"
    write_release_notes "$notes_path" "$version" "$sha" "$minimum_macos"
    log "Creating release $tag"
    gh release create "$tag" "$(release_dmg_path "$version")" "$(release_checksum_path "$version")" \
        --repo "$GITHUB_REPO" \
        --title "$APP_NAME $version" \
        --notes-file "$notes_path" \
        --verify-tag
}

# --- 6. verification ------------------------------------------------------------------------

verify_uploaded_assets() {
    local tag="$1" version="$2" local_sha download_dir dmg_name downloaded_sha
    local_sha="$3"
    dmg_name="$APP_NAME-$version.dmg"
    download_dir="$WORK_DIR/download"
    mkdir -p "$download_dir"
    log "Downloading the release assets back"
    gh release download "$tag" --repo "$GITHUB_REPO" --dir "$download_dir" \
        --pattern "$dmg_name" --pattern "$dmg_name.sha256"
    [[ -f "$download_dir/$dmg_name" ]] || die "release $tag has no $dmg_name asset"
    downloaded_sha="$(sha256_of "$download_dir/$dmg_name")"
    [[ "$downloaded_sha" == "$local_sha" ]] \
        || die "the uploaded $dmg_name hashes to $downloaded_sha, the local one to $local_sha"
    cmp -s "$download_dir/$dmg_name.sha256" "$(release_checksum_path "$version")" \
        || die "the uploaded $dmg_name.sha256 differs from the local one"
    log "The uploaded assets match the local build"
}

main() {
    local version tag sha minimum_macos release_url
    require_confirmation "$@"
    require_tools git gh shasum grep cmp "$PLIST_BUDDY"
    gh auth status >/dev/null 2>&1 || die "gh is not logged in; run: gh auth login"

    # 1. Preconditions — nothing on GitHub changes until all of these pass.
    require_clean_tree
    require_head_pushed
    [[ -d "$EXPORTED_APP" ]] || die "no exported app at $EXPORTED_APP; run scripts/build-release.sh"
    version="$(app_version "$EXPORTED_APP")"
    minimum_macos="$(plist_value "$(bundle_info_plist "$EXPORTED_APP")" LSMinimumSystemVersion)"
    tag="v$version"
    require_release_artifacts "$version"
    require_tag_usable "$tag"
    require_release_absent "$tag"
    sha="$(sha256_of "$(release_dmg_path "$version")")"

    # 2. Secret scan.
    scan_history_for_secrets

    WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/glblook-publish.XXXXXX")"
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM

    # 3–6. Publish.
    make_repository_public
    tag_and_push "$tag" "$version"
    create_release "$tag" "$version" "$sha" "$minimum_macos"
    verify_uploaded_assets "$tag" "$version" "$sha"

    release_url="$(gh release view "$tag" --repo "$GITHUB_REPO" --json url --jq .url)"
    printf '\nPublished %s %s\n  %s\n' "$APP_NAME" "$version" "$release_url"
}

main "$@"
