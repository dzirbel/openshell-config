#!/usr/bin/env bash
# Rebuild the VM, keeping /sandbox and the existing sandbox name/SSH alias.
# Streams /sandbox (minus caches) through an uncompressed tar in host tmpfs;
# gzip in the guest was several times slower than the transfer.
set -euo pipefail
umask 077

sandbox=${1:?Usage: recreate.sh sandbox image policy ssh_config harness [create flags]}
image=${2:?Missing image}
policy=${3:?Missing policy path}
ssh_config=${4:?Missing SSH configuration path}
harness=${5:?Missing harness}
shift 5
[[ $sandbox =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]*$ ]] || { printf 'Invalid sandbox name: %s\n' "$sandbox" >&2; exit 2; }
script_dir=$(dirname -- "${BASH_SOURCE[0]}")

lock_dir="${XDG_RUNTIME_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}}/openshell"
mkdir -p -- "$lock_dir"
exec 9>"$lock_dir/recreate-$sandbox.lock"
flock -n 9 || { printf 'Another make recreate is running for %s.\n' "$sandbox" >&2; exit 1; }

work=$(mktemp -d "${TMPDIR:-/tmp}/openshell-recreate.XXXXXX")
archive=$work/sandbox.tar
replaced=false
ssh_original=

on_exit() {
    local status=$?
    trap - EXIT
    rm -rf -- "$work"
    if (( status != 0 )); then
        if [[ $replaced == false ]]; then
            [[ -z $ssh_original ]] || printf '%s\n' "$ssh_original" >"$ssh_config"
            printf '%s was not replaced.\n' "$sandbox" >&2
        else
            printf '\nFailed to recreate %s after deleting the old sandbox.\n' "$sandbox" >&2
        fi
    fi
    exit "$status"
}
trap on_exit EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

remote() {
    openshell sandbox exec "$sandbox" --no-tty --no-login-shell -- "$@"
}

read_providers() {
    local page token=""
    while :; do
        page=$(openshell sandbox provider list "$sandbox" --output json --page-token "$token") || return
        jq -r '(.providers // [])[].name | strings' <<<"$page" || return
        token=$(jq -r '.next_page_token // empty' <<<"$page") || return
        [[ -n $token ]] || break
    done
}

# Validate inputs before touching the running sandbox.
podman image inspect "$image" >/dev/null
openshell policy lint "$policy" >/dev/null
details=$(openshell sandbox get "$sandbox" --output json)
labeled=$(jq -r '.labels.harness // empty' <<<"$details")
if [[ -n $labeled && $labeled != "$harness" ]]; then
    printf '%s is labeled for %s, not %s; create a new sandbox to switch harnesses.\n' "$sandbox" "$labeled" "$harness" >&2
    exit 1
fi
phase=$(jq -r '.phase // empty' <<<"$details")
providers_out=$(read_providers)
providers=()
[[ -z $providers_out ]] || mapfile -t providers <<<"$providers_out"

# Block SSH reconnects while /sandbox is being migrated.
if [[ -f $ssh_config ]]; then
    ssh_original=$(<"$ssh_config")
    sed -i -E 's/^([[:space:]]*ProxyCommand[[:space:]]).*/\1false/' "$ssh_config"
fi

case ${phase,,} in
    ready) ;;
    stopped)
        echo "Starting $sandbox to read /sandbox..."
        openshell sandbox start "$sandbox"
        ;;
    *)
        echo "Restarting $sandbox ($phase) to read /sandbox..."
        openshell sandbox stop "$sandbox"
        openshell sandbox start "$sandbox"
        ;;
esac

echo "Saving /sandbox..."
# Quiesce user processes in-guest (avoiding a full VM stop/start), then stream
# /sandbox minus regenerable caches and build outputs: every "build" and
# ".gradle" directory beside a Gradle script, Kotlin/Native and Android caches,
# Gradle runtime caches/logs, and Claude Desktop's remote server.
# The lock holds off the JVM trust refresh that runs at boot (see openshell-java-trust).
# shellcheck disable=SC2016 # Expanded by the guest shell.
remote /bin/bash -ec '
    exec 8>/tmp/openshell-java-trust.lock
    flock 8

    quiesce() {
        local sig=$1 p pid cmd found=0
        for p in /proc/[0-9]*; do
            pid=${p#/proc/}
            (( pid != 1 && pid != $$ && pid != PPID )) || continue
            [[ -r $p/cmdline ]] || continue
            cmd=$(tr "\0" " " <"$p/cmdline" 2>/dev/null) || continue
            case $cmd in
                ""|"/bin/sleep infinity "*|*/.openshell-bootstrap/*|*openshell-java-trust*) continue ;;
            esac
            if kill "-$sig" "$pid" 2>/dev/null; then
                found=1
            fi
        done
        return "$found"
    }
    if ! quiesce TERM; then
        sleep 0.2
        if ! quiesce KILL; then
            sleep 0.05
        fi
    fi

    cd /sandbox
    find . \( -path ./.cache -o -path ./.konan -o -path ./.gradle \
        -o -name .git -o -name build \) -prune \
        -o \( -name "build.gradle*" -o -name "settings.gradle*" \) -type f -print |
        awk '\''{ sub(/\/[^\/]*$/, ""); if (!seen[$0]++) { print $0 "/build"; if ($0 != ".") print $0 "/.gradle" } }'\'' \
        >/tmp/openshell-recreate.exclude
    exec tar --no-wildcards -cf - -X /tmp/openshell-recreate.exclude "$@" .
' save \
    --exclude=./.openshell-restore.tar \
    --exclude=./.cache \
    --exclude=./.konan \
    --exclude=./.gradle/caches \
    --exclude=./.gradle/wrapper \
    --exclude=./.gradle/daemon \
    --exclude=./.gradle/native \
    --exclude=./.gradle/.tmp \
    --exclude=./.android/cache \
    --exclude=./.claude/remote/ccd-cli \
    --exclude=./.claude/remote/srv \
    >"$archive"

echo "Recreating $sandbox from $image..."
replaced=true
openshell sandbox delete "$sandbox"
openshell sandbox create --name "$sandbox" --from "$image" --policy "$policy" \
    "${providers[@]/#/--provider=}" "$@"

echo 'Restoring /sandbox...'
# Exec and SSH input is capped at 4 MiB, so the archive goes through upload.
# Stage in guest /tmp (tmpfs) when < 1 GiB to avoid overlay disk churn.
expected_cksum=$(cksum <"$archive")
archive_size=${expected_cksum#* }
staged=/tmp/.openshell-restore.tar
(( archive_size < 1073741824 )) || staged=/sandbox/.openshell-restore.tar
openshell sandbox upload "$sandbox" "$archive" "$staged" --no-git-ignore

# GNU tar accepts an archive cut at a file boundary, so compare size and CRC first.
# shellcheck disable=SC2016 # Expanded by the guest shell.
remote /bin/bash -ec '
    staged=$1 expected=$2
    trap '\''rm -f -- "$staged"'\'' EXIT
    [ "$(cksum <"$staged")" = "$expected" ] || { echo "Uploaded archive checksum mismatch." >&2; exit 1; }
    flock /tmp/openshell-java-trust.lock tar --no-same-owner -xpf "$staged" -C /sandbox
    rm -f -- "$staged"
    if [ -x /usr/local/bin/openshell-java-trust ] &&
        { [ ! -f /tmp/openshell-java-trust/cacerts ] || [ -d /sandbox/.local/jdks ]; }; then
        /usr/local/bin/openshell-java-trust
    fi
' restore "$staged" "$expected_cksum"

"$script_dir/ssh-config.sh" publish "$sandbox" "$ssh_config" "$harness"
printf '\n%s is ready.\n' "$sandbox"
