#!/usr/bin/env bash
set -euo pipefail
umask 077

usage() {
    cat <<'HELP'
Usage: git sandbox-checkout SANDBOX [BRANCH [WORKDIR]]

Seed a new checkout from a local branch and add the sandbox as a Git remote.
BRANCH defaults to the current branch. WORKDIR defaults to /sandbox/project/<repo>.
HELP
}
fail() { printf '%s\n' "$*" >&2; exit 1; }

[[ ${1:-} != -h && ${1:-} != --help ]] || { usage; exit 0; }
(( $# >= 1 && $# <= 3 )) || { usage >&2; exit 2; }
sandbox=$1
[[ $sandbox =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]] || fail 'Invalid sandbox name.'
remote_name="sandbox-$sandbox"
if git remote get-url "$remote_name" >/dev/null 2>&1; then
    fail "Remote $remote_name already exists. Use git fetch or git push to update it."
fi

root=$(git rev-parse --show-toplevel)
branch=${2:-$(git branch --show-current)}
ref="refs/heads/$branch"
if ! git show-ref --verify --quiet "$ref"; then
    fail 'Choose an existing local branch with at least one commit.'
fi
workdir=${3:-/sandbox/project/${root##*/}}
workdir=${workdir%/}
name=${workdir##*/}
[[ $workdir == /sandbox/* && $workdir != *$'\n'* && $workdir != *$'\r'* &&
   -n $name && $name != . && $name != .. ]] || fail 'WORKDIR must name a new directory inside /sandbox.'

repo_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
config="$repo_dir/.openshell/ssh/$sandbox.conf"
"$repo_dir/scripts/ssh-config.sh" check "$sandbox"
if [[ ! -r $config ]]; then
    "$repo_dir/scripts/ssh-config.sh" publish "$sandbox" "$config"
fi
host=$(awk '/^Host / { print $2; exit }' "$config")
[[ $host =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]] || fail "Invalid SSH Host alias in $config."

guest() {
    openshell sandbox exec --name "$sandbox" --no-tty --no-login-shell -- "$@" </dev/null
}

temporary=$(mktemp -d)
stage=
cleanup() {
    rm -rf -- "$temporary"
    if [[ -n $stage ]] && ! guest /bin/rm -rf -- "$stage"; then
        printf 'Could not remove sandbox staging directory %s\n' "$stage" >&2
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Stage on the destination filesystem and publish without replacing an existing checkout.
# shellcheck disable=SC2016
stage_path=$(guest /bin/bash -euc '
    parent=$(realpath -m -- "${1%/*}")
    [[ $parent == /sandbox || $parent == /sandbox/* ]] ||
        { echo "WORKDIR must resolve inside /sandbox." >&2; exit 1; }
    destination=$parent/${1##*/}
    [[ ! -e $destination && ! -L $destination ]] ||
        { printf "Checkout already exists at %s\n" "$destination" >&2; exit 1; }
    mkdir -p -- "$parent"
    mktemp -d -- "$parent/.openshell-checkout.XXXXXX"
' bash "$workdir")
[[ $stage_path == /sandbox/* && ${stage_path##*/} =~ ^\.openshell-checkout\.[a-zA-Z0-9]{6}$ ]] ||
    fail 'Unexpected sandbox staging path.'
stage=$stage_path
workdir="${stage%/*}/$name"

bundle="$temporary/source.bundle"
git bundle create "$bundle" "$ref"
checksum=$(sha256sum <"$bundle")
openshell sandbox upload "$sandbox" "$bundle" "$stage/" --no-git-ignore

# shellcheck disable=SC2016
guest /bin/bash -euc '
    bundle=$1/source.bundle
    checksum=$(sha256sum <"$bundle")
    [[ ${checksum%% *} == "$2" ]] || { echo "Bundle checksum mismatch." >&2; exit 1; }
    git -c core.hooksPath=/dev/null clone --template= --origin origin --no-tags --no-recurse-submodules \
        --single-branch --branch "$3" -- "$bundle" "$1/checkout"
    git -C "$1/checkout" remote remove origin
    git -C "$1/checkout" config receive.denyCurrentBranch updateInstead
    git -C "$1/checkout" config receive.denyNonFastForwards false
    git -C "$1/checkout" config receive.denyDeletes true
' bash "$stage" "${checksum%% *}" "$branch"

# Confirm the same SSH route ordinary host Git commands will use before publishing.
if ! git ls-remote --exit-code "$host:$stage/checkout" "$ref" >/dev/null; then
    fail "Git could not reach $host. Check your SSH Include for $repo_dir/.openshell/ssh/*.conf."
fi

url="$host:$workdir"
# shellcheck disable=SC2016
guest /bin/bash -euc '
    mv -nT -- "$1" "$2"
    [[ ! -e $1 ]] || { printf "Checkout already exists at %s\n" "$2" >&2; exit 1; }
' bash "$stage/checkout" "$workdir"

if ! git remote add --no-tags "$remote_name" "$url"; then
    printf 'Checkout created. To register it under an available remote name, run:\n  git remote add --no-tags %q %q\n' \
        "$remote_name" "$url" >&2
    exit 1
fi
printf 'Checked out %s at %s. To fetch its branches:\n  git fetch %q\n' "$branch" "$url" "$remote_name"
