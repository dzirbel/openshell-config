#!/usr/bin/env bash
set -euo pipefail

usage() { printf 'Usage: git sandbox-rebase REMOTE_BRANCH [BASE]\n'; }
[[ ${1:-} != -h && ${1:-} != --help ]] || { usage; exit 0; }
(( $# >= 1 && $# <= 2 )) || { usage >&2; exit 2; }
fail() { printf '%s\n' "$*" >&2; exit 1; }

tracking="refs/remotes/${1#refs/remotes/}"
[[ $tracking =~ ^refs/remotes/(sandbox-[a-zA-Z0-9_.-]+)/(.+)$ ]] ||
    fail 'Select a branch from a sandbox-* remote.'
remote=${BASH_REMATCH[1]}
branch="refs/heads/${BASH_REMATCH[2]}"
git check-ref-format "$branch" || fail 'Invalid branch name.'
if git symbolic-ref -q "$tracking" >/dev/null; then
    fail 'Select a branch directly.'
fi

# A forced update must go to the same single repository we fetched.
fetch_url=$(git remote get-url "$remote")
push_urls=$(git remote get-url --push --all "$remote")
[[ $fetch_url == "$push_urls" ]] || fail "Fetch and push URLs differ for $remote."

base_ref="refs/heads/${2:-master}"
base=$(git show-ref --verify --hash "$base_ref") || fail "Missing local branch: $base_ref"
git fetch --no-tags --no-recurse-submodules --no-write-fetch-head \
    "$remote" "+$branch:$tracking"
old_tip=$(git show-ref --verify --hash "$tracking")
git merge-base "$base" "$old_tip" >/dev/null || fail 'The branches have no common history.'
if git merge-base --is-ancestor "$base" "$old_tip"; then
    printf '%s already contains %s.\n' "$tracking" "$base_ref"
    exit
fi

worktree=$(mktemp -d "${TMPDIR:-/tmp}/sandbox-rebase.XXXXXX")
git worktree add --detach "$worktree" "$old_tip" || { rmdir -- "$worktree"; exit 1; }
push=(git -C "$worktree" push --no-follow-tags --recurse-submodules=no
    "--force-with-lease=$branch:$old_tip" "$remote" "HEAD:$branch")

if git -C "$worktree" rebase --rebase-merges --no-update-refs --no-autostash "$base" &&
    "${push[@]}"; then
    git worktree remove "$worktree"
else
    printf 'Worktree kept at %s\n' "$worktree" >&2
    printf 'After finishing the rebase and addressing any push error, retry with:\n  ' >&2
    printf '%q ' "${push[@]}" >&2
    printf '\n' >&2
    exit 1
fi
