#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'HELP'
Usage: git sandbox-push [BRANCH]

Force-push a local branch to the same branch on every sandbox-* remote that
already has it. Each push is leased to the last fetched tip, so sandbox commits
that have not been fetched are never overwritten. BRANCH defaults to the
current branch.
HELP
}
[[ ${1:-} != -h && ${1:-} != --help ]] || { usage; exit 0; }
(( $# <= 1 )) || { usage >&2; exit 2; }
fail() { printf '%s\n' "$*" >&2; exit 1; }

branch=${1:-$(git branch --show-current)}
branch=${branch#refs/heads/}
[[ -n $branch ]] || fail 'Check out a branch or name one.'
ref="refs/heads/$branch"
local_tip=$(git show-ref --verify --hash "$ref") || fail "Missing local branch: $ref"

failed=()
pushed=0
while IFS= read -r remote; do
    [[ $remote =~ ^sandbox-[a-zA-Z0-9_.-]+$ ]] || continue
    tracking="refs/remotes/$remote/$branch"

    # Only update sandboxes known to have the branch, and only over a fetched tip.
    if ! old_tip=$(git show-ref --verify --hash "$tracking" 2>/dev/null); then
        printf '%s: skipped, no fetched %s\n' "$remote" "$branch"
        continue
    fi
    # A forced update must go to the same single repository we fetched.
    fetch_url=$(git remote get-url "$remote")
    push_urls=$(git remote get-url --push --all "$remote")
    if [[ $fetch_url != "$push_urls" ]]; then
        printf '%s: fetch and push URLs differ\n' "$remote" >&2
        failed+=("$remote")
        continue
    fi

    if [[ $old_tip == "$local_tip" ]]; then
        printf '%s: %s already at %s\n' "$remote" "$branch" "$(git rev-parse --short "$local_tip")"
    else
        dropped=$(git rev-list --count "$local_tip..$old_tip")
        printf '%s: %s %s -> %s, replacing %s commit(s) not in %s\n' "$remote" "$branch" \
            "$(git rev-parse --short "$old_tip")" "$(git rev-parse --short "$local_tip")" "$dropped" "$ref"
    fi
    # The sandbox's updateInstead rejects pushes to a checked-out branch with local changes.
    if git push --no-follow-tags --recurse-submodules=no \
        "--force-with-lease=$ref:$old_tip" "$remote" "$ref:$ref"; then
        pushed=$((pushed + 1))
    else
        failed+=("$remote")
    fi
done < <(git remote)

if (( ${#failed[@]} )); then
    printf 'Push failed for: %s\n' "${failed[*]}" >&2
    exit 1
fi
(( pushed )) || fail "No sandbox remote has a fetched $branch. Fetch the sandboxes first."
