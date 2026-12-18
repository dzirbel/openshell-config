#!/usr/bin/env bash
# Local client setup for make install. Dependency checks only report. Each
# setup step shows its changes first and makes them only after confirmation.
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
trap '[[ -z $temporary ]] || rm -f -- "$temporary"' EXIT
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

# Without a terminal nothing is changed; the planned changes are still listed.
confirm() {
    local answer
    if [[ ! -t 0 ]]; then
        skip 'No terminal to confirm; run make install interactively to apply.'
        return 1
    fi
    # Enter accepts; end of input (Ctrl-D) declines.
    IFS= read -r -p "  $1 [Y/n] " answer || { printf '\n'; return 1; }
    case $answer in
        '' | [yY] | [yY][eE][sS]) return 0 ;;
        *) skip 'Left unchanged.'; return 1 ;;
    esac
}

check_dependencies() {
    section 'Dependencies (checked only; install or fix these yourself)'

    local platform
    platform="$(uname -s) $(uname -m)"
    if [[ $platform == 'Linux x86_64' ]]; then
        ok 'Linux x86-64'
    else
        fail "Sandbox targets expect Linux x86-64, found $platform."
    fi

    if (( BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4) )); then
        ok "Bash $BASH_VERSION"
    else
        fail "Bash 4.4 or newer is required, found $BASH_VERSION."
    fi

    local make_version
    if make_version=$(make --version 2>/dev/null) && [[ $make_version == 'GNU Make '* ]]; then
        ok "${make_version%%$'\n'*}"
    else
        fail 'GNU Make not found.'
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
            fail "$tool not found (needed for ${entry#*:})."
        fi
    done
    (( ${#found[@]} == 0 )) || ok "Found ${found[*]}"
    have shellcheck || info 'shellcheck not found (optional, for local script checks).'

    if have podman; then
        local rootless
        if ! rootless=$(podman info --format '{{.Host.Security.Rootless}}' 2>/dev/null); then
            fail 'podman info failed; check the Podman installation.'
        elif [[ $rootless == true ]]; then
            ok 'Podman uses the rootless image store of the current user.'
        else
            warn 'Podman is not rootless; OpenShell reads images from the current user'"'"'s store.'
        fi
    fi

    check_openshell
}

check_openshell() {
    if ! have openshell; then
        fail "OpenShell not found; versions.mk expects $openshell_version."
        return
    fi

    local version
    version=$(openshell --version 2>/dev/null) || version=
    version=${version##* }
    if [[ $version == "$openshell_version" ]]; then
        ok "OpenShell CLI $version"
    else
        warn "OpenShell CLI ${version:-(unknown version)}; versions.mk expects $openshell_version."
    fi

    if ! have jq || ! have timeout; then
        skip 'OpenShell gateway checks need jq and timeout.'
        return
    fi

    local status gateway server_version
    if ! status=$(timeout 15s openshell status --output json 2>/dev/null) || \
        ! jq -e '.status == "connected"' <<<"$status" >/dev/null 2>&1; then
        fail 'The active OpenShell gateway is not connected; check openshell status.'
        return
    fi
    gateway=$(jq -r '.gateway // "(unnamed)"' <<<"$status")
    server_version=$(jq -r '.version // empty' <<<"$status")
    if [[ $server_version == "$version" ]]; then
        ok "Gateway $gateway is connected (version $server_version)."
    else
        warn "Gateway $gateway is connected but reports version ${server_version:-(unknown)}, CLI is ${version:-(unknown)}."
    fi

    local gateway_info drivers
    if ! gateway_info=$(timeout 15s openshell gateway info --output json 2>/dev/null) || \
        ! drivers=$(jq -r '[.compute_drivers[]?.name] | join(", ")' <<<"$gateway_info" 2>/dev/null); then
        fail 'Could not read the gateway compute drivers; check openshell gateway info.'
    elif [[ ", $drivers, " == *', vm, '* ]]; then
        ok 'Gateway uses the VM compute driver.'
    else
        fail "Gateway compute drivers are ${drivers:-(none)}; the sandbox targets expect vm."
    fi

    local providers
    if providers=$(timeout 15s openshell provider list --names 2>/dev/null) && \
        grep -qx openrouter <<<"$providers"; then
        ok 'OpenRouter provider exists.'
    else
        info 'No openrouter provider; run make provider-init to use OpenCode.'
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

    local previous=
    mkdir -p -- "$dir"
    if [[ -e $dropin ]]; then
        previous=$(mktemp "$dropin.previous.XXXXXX")
        cp -p -- "$dropin" "$previous"
    fi
    temporary=$(mktemp "$dropin.XXXXXX")
    printf '%s\n' "$content" >"$temporary"
    mv -fT -- "$temporary" "$dropin"
    temporary=
    # Validate the merged configuration the gateway will load on its next start.
    if have openshell-gateway && ! openshell-gateway config preflight >/dev/null; then
        if [[ -n $previous ]]; then mv -fT -- "$previous" "$dropin"; else rm -f -- "$dropin"; fi
        fail "The gateway rejected $dropin; it was not kept."
        return
    fi
    [[ -z $previous ]] || rm -f -- "$previous"
    ok "Wrote $dropin."
    detail 'Restart the gateway to apply it; this restarts every running sandbox:' \
        'systemctl --user restart openshell-gateway'
}

setup_ssh_include() {
    section 'SSH include for sandbox host aliases'
    if ! have ssh; then
        skip 'ssh not found.'
        return
    fi

    local config=$HOME/.ssh/config pattern="$root/.openshell/ssh/*.conf" include position
    include="Include $pattern"
    [[ $pattern != *[[:space:]]* ]] || include="Include \"$pattern\""

    # Report the first matching Include and whether a Host or Match block precedes it.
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
            warn "$config includes $pattern inside a Host or Match block."
            detail 'Move that Include line above the first Host or Match line.'
            return
            ;;
    esac

    plan add "$include"
    detail "at the top of $config"
    confirm "Add this line to $config?" || return 0

    local target
    [[ -d $HOME/.ssh ]] || mkdir -m 700 -- "$HOME/.ssh"
    # Replace the resolved file so a symlinked config keeps its link.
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
    ok "Added the Include line to $config."
}

setup_git_aliases() {
    section 'Git aliases'
    if ! have git; then
        skip 'git not found.'
        return
    fi
    # The alias runs through the shell in double quotes.
    if [[ $root == *[\"\\\$\`]* ]]; then
        fail "Cannot quote $root in a Git alias; move the checkout to a simpler path."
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
    confirm "Write ${#pending[@]} alias(es) to your global Git config?" || return 0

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
        skip 'Sublime Merge not found (no smerge command or configuration directory).'
        return
    fi
    have python3 || info 'python3 not found; the "Sandbox: force push" and "Sandbox: delete" menu items need it.'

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
    confirm "Copy ${#pending[@]} menu file(s) into $dir?" || return 0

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
    printf '  %d check(s) failed and %d warning(s); see above.\n' "$failures" "$warnings"
    exit 1
elif (( warnings > 0 )); then
    printf '  Everything required was found, with %d warning(s); see above.\n' "$warnings"
else
    printf '  Everything appears to be working.\n'
fi
