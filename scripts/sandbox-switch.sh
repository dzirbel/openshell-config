#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'HELP'
Usage: git sandbox-switch REMOTE_BRANCH

Check out an existing sandbox branch in the sandbox's main checkout, e.g.
sandbox-dev/feature. Refuses if the checkout has uncommitted or untracked
changes. Afterwards REMOTE/HEAD on the host names the checked-out branch.
HELP
}
[[ ${1:-} != -h && ${1:-} != --help ]] || { usage; exit 0; }
(( $# == 1 )) || { usage >&2; exit 2; }
fail() { printf '%s\n' "$*" >&2; exit 1; }

tracking="refs/remotes/${1#refs/remotes/}"
[[ $tracking =~ ^refs/remotes/sandbox-([a-zA-Z0-9][a-zA-Z0-9_.-]*)/(.+)$ ]] ||
    fail 'Select a branch from a sandbox-* remote.'
sandbox=${BASH_REMATCH[1]}
remote="sandbox-$sandbox"
branch=${BASH_REMATCH[2]}
git check-ref-format "refs/heads/$branch" || fail 'Invalid branch name.'
if git symbolic-ref -q "$tracking" >/dev/null; then
    fail 'Select a branch directly.'
fi

# sandbox-checkout registers the remote as HOST:WORKDIR.
url=$(git config --get "remote.$remote.url") || fail "Missing remote: $remote"
workdir=${url#*:}
[[ $url == *:* && $workdir == /sandbox/* && $workdir != *$'\n'* ]] ||
    fail "Unexpected URL for $remote: $url"

# shellcheck disable=SC2016
openshell sandbox exec "$sandbox" --no-tty --no-login-shell -- /bin/bash -euc '
    cd -- "$1"
    git show-ref --verify --quiet "refs/heads/$2" || { printf "No branch %s in %s\n" "$2" "$1" >&2; exit 1; }
    if [[ $(git symbolic-ref -q HEAD || true) == "refs/heads/$2" ]]; then
        printf "%s is already checked out.\n" "$2"
        exit
    fi
    if [[ -n $(git status --porcelain) ]]; then
        printf "%s has uncommitted or untracked changes; commit or stash them first:\n" "$1" >&2
        git status --short >&2
        exit 1
    fi
    git -c core.hooksPath=/dev/null switch --no-guess -- "$2"
' bash "$workdir" "$branch" </dev/null

git remote set-head "$remote" --auto
