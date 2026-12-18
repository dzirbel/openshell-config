#!/usr/bin/env bash
# Host setup for make install: checks dependencies, then prompts before each change.
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
openshell_version=${OPENSHELL_VERSION:?Run this through make install}
bootstrap_image=${VM_BOOTSTRAP_IMAGE:?Run this through make install}

if [[ -t 1 && ${TERM:-dumb} != dumb ]]; then
    bold=$'\e[1m' red=$'\e[31m' green=$'\e[32m' yellow=$'\e[33m' reset=$'\e[0m'
else
    bold='' red='' green='' yellow='' reset=''
fi
failures=0
warnings=0
temporary=
previous_dropin=
trap '[[ -z $temporary ]] || rm -f -- "$temporary"; [[ -z $previous_dropin ]] || rm -f -- "$previous_dropin"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

section() { printf '\n%s%s%s\n' "$bold" "$1" "$reset"; }
line() { printf '  %s%-8s%s%s\n' "$1" "$2" "$reset" "$3"; }
ok() { line "$green" ok "$*"; }
warn() { line "$yellow" warn "$*"; warnings=$((warnings + 1)); }
fail() { line "$red" fail "$*"; failures=$((failures + 1)); }
info() { line '' info "$*"; }
skip() { line '' skip "$*"; }
plan() { line "$bold" "$1" "$2"; }
detail() { printf '          %s\n' "$@"; }
have() { command -v "$1" >/dev/null 2>&1; }
plural() { (( $1 == 1 )) && printf '%s' "$2" || printf '%s' "$3"; }

# In non-interactive mode, list planned changes without applying them.
confirm() {
    local answer
    if [[ ! -t 0 ]]; then
        skip 'Non-interactive shell; re-run interactively to apply'
        return 1
    fi
    # Enter accepts; EOF (Ctrl-D) declines.
    IFS= read -r -p "  $1 [Y/n] " answer || { printf '\n'; return 1; }
    case $answer in
        '' | [yY] | [yY][eE][sS]) return 0 ;;
        *) skip 'Skipped'; return 1 ;;
    esac
}

check_dependencies() {
    section 'Dependencies'

    local platform
    platform="$(uname -s) $(uname -m)"
    if [[ $platform == 'Linux x86_64' ]]; then
        ok 'Linux x86-64'
    else
        fail "Expected Linux x86-64, found $platform"
    fi

    if (( BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4) )); then
        ok "Bash $BASH_VERSION"
    else
        fail "Need Bash 4.4+, found $BASH_VERSION"
    fi

    local make_version
    if make_version=$(make --version 2>/dev/null) && [[ $make_version == 'GNU Make '* ]]; then
        ok "${make_version%%$'\n'*}"
    else
        fail 'GNU Make not found'
    fi

    local entry tool
    local -a found=()
    local -a tools=(
        'git:sandbox Git scripts'
        'ssh:sandbox SSH access'
        'podman:make build'
        'jq:OpenShell JSON output'
        'curl:scripts/install-openshell.sh'
        'tar:scripts/install-openshell.sh'
        'gzip:scripts/install-openshell.sh'
        'flock:make recreate locking'
        'cksum:make recreate archive checks'
        'sha256sum:sandbox Git and install checksums'
        'timeout:gateway checks'
    )
    for entry in "${tools[@]}"; do
        tool=${entry%%:*}
        if have "$tool"; then
            found+=("$tool")
        else
            fail "$tool not found (needed for ${entry#*:})"
        fi
    done
    (( ${#found[@]} == 0 )) || ok "Found ${found[*]}"
    have shellcheck || info 'shellcheck not found (optional, for local script checks)'

    if have podman; then
        local rootless
        if ! rootless=$(podman info --format '{{.Host.Security.Rootless}}' 2>/dev/null); then
            fail 'podman info failed'
        elif [[ $rootless == true ]]; then
            ok 'Podman (rootless)'
        else
            warn "Podman is not rootless; OpenShell expects the current user's image store"
        fi
    fi

    check_openshell
}

check_openshell() {
    if ! have openshell; then
        fail "openshell not found (versions.mk expects $openshell_version)"
        return
    fi

    local version
    version=$(openshell --version 2>/dev/null) || version=
    version=${version##* }
    if [[ $version == "$openshell_version" ]]; then
        ok "OpenShell CLI $version"
    else
        warn "OpenShell CLI ${version:-unknown} (versions.mk expects $openshell_version)"
    fi

    if ! have jq || ! have timeout; then
        skip 'Skipping gateway checks (need jq and timeout)'
        return
    fi

    local status gateway server_version
    if ! status=$(timeout 15s openshell status --output json 2>/dev/null) || \
        ! jq -e '.status == "connected"' <<<"$status" >/dev/null 2>&1; then
        fail 'OpenShell gateway not connected (check openshell status)'
        return
    fi
    gateway=$(jq -r '.gateway // "(unnamed)"' <<<"$status")
    server_version=$(jq -r '.version // empty' <<<"$status")
    if [[ $server_version == "$version" ]]; then
        ok "Gateway $gateway connected ($server_version)"
    else
        warn "Gateway $gateway version mismatch: gateway ${server_version:-unknown}, CLI ${version:-unknown}"
    fi

    local gateway_info drivers
    if ! gateway_info=$(timeout 15s openshell gateway info --output json 2>/dev/null) || \
        ! drivers=$(jq -r '[.compute_drivers[]?.name] | join(", ")' <<<"$gateway_info" 2>/dev/null); then
        fail 'Could not read gateway compute drivers (check openshell gateway info)'
    elif [[ ", $drivers, " == *', vm, '* ]]; then
        ok 'Gateway VM driver enabled'
    else
        fail "Gateway lacks vm driver (found: ${drivers:-none})"
    fi

    local providers
    if providers=$(timeout 15s openshell provider list --names 2>/dev/null) && \
        grep -qx openrouter <<<"$providers"; then
        ok 'OpenRouter provider configured'
    else
        info 'No openrouter provider (run make provider-init for OpenCode)'
    fi
}

setup_gateway_bootstrap_image() {
    section 'Gateway VM bootstrap image'
    local dir=${XDG_CONFIG_HOME:-$HOME/.config}/openshell/gateway.d
    local dropin=$dir/50-openshell-config.toml content
    content=$(cat <<EOF
# Written by make install from versions.mk VM_BOOTSTRAP_IMAGE in
# $root
# The digest pin lets the gateway start sandboxes without the image registry.
[openshell]
version = 2

[openshell.drivers.vm]
bootstrap_image = "$bootstrap_image"
EOF
)
    if [[ -f $dropin ]] && cmp -s -- "$dropin" <(printf '%s\n' "$content"); then
        ok "$dropin pins $bootstrap_image"
        return
    fi
    if [[ -e $dropin ]]; then
        plan replace "$dropin"
        diff -u --label installed --label repository -- "$dropin" <(printf '%s\n' "$content") | \
            sed 's/^/          /' || true
    else
        plan add "$dropin"
        detail "bootstrap_image = \"$bootstrap_image\""
    fi
    confirm "Write $dropin?" || return 0

    mkdir -p -- "$dir"
    if [[ -e $dropin ]]; then
        previous_dropin=$(mktemp "$dropin.previous.XXXXXX")
        cp -p -- "$dropin" "$previous_dropin"
    fi
    temporary=$(mktemp "$dropin.XXXXXX")
    printf '%s\n' "$content" >"$temporary"
    mv -fT -- "$temporary" "$dropin"
    temporary=
    # Validate the merged gateway config before keeping the drop-in.
    if have openshell-gateway && ! openshell-gateway config preflight >/dev/null; then
        if [[ -n $previous_dropin ]]; then mv -fT -- "$previous_dropin" "$dropin"; else rm -f -- "$dropin"; fi
        previous_dropin=
        fail "Gateway rejected $dropin; reverted"
        return
    fi
    if [[ -n $previous_dropin ]]; then
        rm -f -- "$previous_dropin"
        previous_dropin=
    fi
    ok "Wrote $dropin"
    detail 'Restart the gateway to apply (restarts running sandboxes):' \
        'systemctl --user restart openshell-gateway'
}

setup_ssh_include() {
    section 'SSH config'
    if ! have ssh; then
        skip 'ssh not found'
        return
    fi

    local config=$HOME/.ssh/config pattern="$root/.openshell/ssh/*.conf" include position
    include="Include $pattern"
    [[ $pattern != *[[:space:]]* ]] || include="Include \"$pattern\""

    # Check if the Include already exists and whether any Host/Match precedes it.
    position=
    if [[ -f $config ]]; then
        position=$(awk -v pattern="$pattern" '
            tolower($1) == "host" || tolower($1) == "match" { scoped = 1 }
            tolower($1) == "include" && index($0, pattern) { print (scoped ? "scoped" : "top"); exit }
        ' "$config")
    fi
    case $position in
        top) ok "$config includes $pattern"; return ;;
        scoped)
            warn "$config includes $pattern inside a Host/Match block"
            detail 'Move that Include line above the first Host or Match block'
            return
            ;;
    esac

    plan add "$include"
    detail "at top of $config"
    confirm "Add Include line to $config?" || return 0

    local target
    [[ -d $HOME/.ssh ]] || mkdir -m 700 -- "$HOME/.ssh"
    # Resolve symlinks so mv updates the target rather than replacing the link.
    target=$(realpath -m -- "$config")
    temporary=$(mktemp "$target.XXXXXX")
    {
        printf '%s\n' "$include"
        if [[ -s $target ]]; then
            printf '\n'
            cat -- "$target"
        fi
    } >"$temporary"
    [[ ! -e $target ]] || chmod --reference="$target" -- "$temporary"
    mv -fT -- "$temporary" "$target"
    temporary=
    ok "Updated $config"
}

setup_git_aliases() {
    section 'Git aliases'
    if ! have git; then
        skip 'git not found'
        return
    fi
    # The alias runs through the shell in double quotes.
    if [[ $root == *[\"\\\$\`]* ]]; then
        fail "Path contains characters that cannot be quoted in a Git alias: $root"
        return
    fi

    local name value current
    local -a pending=()
    for name in sandbox-checkout sandbox-rebase sandbox-push sandbox-switch; do
        value="!\"$root/scripts/$name.sh\""
        current=$(git config --global --get "alias.$name" 2>/dev/null) || current=
        if [[ $current == "$value" ]]; then
            ok "git $name"
            continue
        fi
        pending+=("$name")
        if [[ -z $current ]]; then
            plan add "alias.$name = $value"
        else
            plan change "alias.$name"
            detail "from $current" "to   $value"
        fi
    done
    (( ${#pending[@]} > 0 )) || return 0
    confirm "Set ${#pending[@]} Git $(plural "${#pending[@]}" alias aliases) globally?" || return 0

    for name in "${pending[@]}"; do
        git config --global "alias.$name" "!\"$root/scripts/$name.sh\""
        ok "Set git $name"
    done
}

setup_sublime_merge() {
    section 'Sublime Merge menus'
    local base=${XDG_CONFIG_HOME:-$HOME/.config}/sublime-merge
    local flatpak=$HOME/.var/app/com.sublimemerge.App/config/sublime-merge
    if [[ ! -d $base && -d $flatpak ]]; then
        base=$flatpak
    elif [[ ! -d $base ]] && ! have smerge; then
        skip 'Sublime Merge not found'
        return
    fi
    have python3 || info 'python3 not found (needed by "Sandbox: force push" and "Sandbox: delete" menu items)'

    local dir=$base/Packages/User source name destination
    local -a pending=()
    for source in "$root"/sublime-merge/*.sublime-menu; do
        name=${source##*/}
        destination=$dir/$name
        if [[ -f $destination ]] && cmp -s -- "$source" "$destination"; then
            ok "$destination"
            continue
        fi
        pending+=("$source")
        if [[ -e $destination ]]; then
            plan replace "$destination"
            diff -u --label installed --label repository -- "$destination" "$source" | \
                sed 's/^/          /' || true
        else
            plan add "$destination"
        fi
    done
    (( ${#pending[@]} > 0 )) || return 0
    confirm "Copy ${#pending[@]} menu $(plural "${#pending[@]}" file files) to $dir?" || return 0

    mkdir -p -- "$dir"
    for source in "${pending[@]}"; do
        cp -- "$source" "$dir/"
        ok "Copied ${source##*/}"
    done
}

check_dependencies
setup_gateway_bootstrap_image
setup_ssh_include
setup_git_aliases
setup_sublime_merge

section Summary
if (( failures > 0 )); then
    printf '  %d %s failed, %d %s.\n' "$failures" "$(plural "$failures" check checks)" \
        "$warnings" "$(plural "$warnings" warning warnings)"
    exit 1
elif (( warnings > 0 )); then
    printf '  All required checks passed (%d %s).\n' "$warnings" "$(plural "$warnings" warning warnings)"
else
    printf '  All checks passed.\n'
fi
