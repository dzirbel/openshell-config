#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'HELP'
Usage: git sandbox-rebase REMOTE_BRANCH [BASE]

Rebase a sandbox-* remote branch onto local BASE (default: master) in a
temporary worktree and force-push it back with lease.
HELP
}
[[ ${1:-} != -h && ${1:-} != --help ]] || { usage; exit 0; }
(( $# >= 1 && $# <= 2 )) || { usage >&2; exit 2; }
fail() { printf '%s\n' "$*" >&2; exit 1; }

tracking="refs/remotes/${1#refs/remotes/}"
[[ $tracking =~ ^refs/remotes/(sandbox-[a-zA-Z0-9_.-]+)/(.+)$ ]] ||
    fail "Expected a sandbox-* remote branch: $1"
remote=${BASH_REMATCH[1]}
branch_name=${BASH_REMATCH[2]}
branch="refs/heads/$branch_name"
git check-ref-format "$branch" || fail "Invalid branch name: $branch_name"
if git symbolic-ref -q "$tracking" >/dev/null; then
    fail "Expected a branch, not a symbolic ref: $1"
fi

# Ensure fetch and push point to the same single URL before force-pushing.
fetch_url=$(git remote get-url "$remote")
push_urls=$(git remote get-url --push --all "$remote")
[[ $fetch_url == "$push_urls" ]] || fail "Fetch and push URLs differ for $remote."

base_branch=${2:-master}
base_branch=${base_branch#refs/heads/}
base_ref="refs/heads/$base_branch"
base=$(git show-ref --verify --hash "$base_ref") || fail "Local branch not found: $base_branch"
git fetch --no-tags --no-recurse-submodules --no-write-fetch-head \
    "$remote" "+$branch:$tracking"
old_tip=$(git show-ref --verify --hash "$tracking")
git merge-base "$base" "$old_tip" >/dev/null || fail "No common ancestor between $base_branch and $remote/$branch_name."
if git merge-base --is-ancestor "$base" "$old_tip"; then
    printf '%s/%s already contains %s.\n' "$remote" "$branch_name" "$base_branch"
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
    printf 'Kept worktree at %s\n' "$worktree" >&2
    printf 'Finish resolving/rebasing, then push with:\n  ' >&2
    printf '%q ' "${push[@]}" >&2
    printf '\n' >&2
    exit 1
fi
