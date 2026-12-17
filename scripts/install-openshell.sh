#!/usr/bin/env bash
# Upgrade the Fedora x86_64 RPM installation and its standalone VM driver.
set -euo pipefail
umask 077

die() { printf 'install-openshell: %s\n' "$*" >&2; exit 1; }

if [[ $# != 1 || ! $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo 'Usage: scripts/install-openshell.sh VERSION (for example, 0.1.12)' >&2
    exit 2
fi
version=$1
# Starting with 0.1.13, core releases publish neither RPMs nor the VM driver.
# They move to ai-openshell/packages as one openshell RPM with an openshelld
# service, which needs a different upgrade and migration path than this one.
[[ $(printf '%s\n' "$version" 0.1.12 | sort -V | tail -n 1) == 0.1.12 ]] || \
    die "OpenShell $version has no openshell-gateway RPM or standalone VM driver; see https://github.com/ai-openshell/packages."
(( EUID != 0 )) || die 'Run as the user who owns the OpenShell gateway.'
[[ $(rpm --eval '%{_arch}') == x86_64 && -n $(rpm --eval '%{?fedora}') ]] || \
    die 'This script upgrades the Fedora x86_64 RPM installation.'

service=openshell-gateway.service
[[ $(systemctl --user show --property=LoadState --value "$service") == loaded ]] || \
    die 'The OpenShell user gateway service must already be installed.'
driver_dir="$HOME/.local/libexec/openshell"
driver="$driver_dir/openshell-driver-vm"
mkdir -p -- "$driver_dir"
exec {lock_fd}<"$driver_dir"
flock -n "$lock_fd" || die 'Another OpenShell upgrade is running.'

packages=(openshell openshell-gateway)
if rpm -q --quiet openshell-prover; then
    packages+=(openshell-prover)
fi
previous_rpms=$(rpm -q "${packages[@]}") || die 'Install the OpenShell RPMs before upgrading.'
rpm_changes=false
for package in "${packages[@]}"; do
    installed_version=$(rpm -q --queryformat '%{VERSION}' "$package")
    newest=$(printf '%s\n' "$installed_version" "$version" | sort -V | tail -n 1)
    [[ $newest == "$version" ]] || die "$package $installed_version is newer than the requested $version."
    [[ $installed_version == "$version" ]] || rpm_changes=true
done

driver_changes=true
if [[ -x $driver ]]; then
    installed_driver=$("$driver" --version 2>/dev/null || true)
    if [[ $installed_driver =~ ^openshell-driver-vm[[:space:]]([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
        newest=$(printf '%s\n' "${BASH_REMATCH[1]}" "$version" | sort -V | tail -n 1)
        [[ $newest == "$version" ]] || \
            die "openshell-driver-vm ${BASH_REMATCH[1]} is newer than the requested $version."
        [[ ${BASH_REMATCH[1]} != "$version" ]] || driver_changes=false
    fi
fi

download() {
    local name=$1
    curl --fail --silent --show-error --location --retry 3 \
        --proto '=https' --proto-redir '=https' --output "$stage/$name" "$release_url/$name"
}

download_verified() {
    local name=$1 digest
    digest=$(awk -v name="$name" '$2 == name || $2 == "*" name { print $1 }' "$manifest")
    [[ $digest =~ ^[a-fA-F0-9]{64}$ ]] || die "Missing or invalid release checksum for $name."
    printf 'Downloading %s\n' "$name"
    download "$name"
    printf '%s  %s\n' "$digest" "$stage/$name" | sha256sum --check --status || \
        die "Checksum mismatch for $name."
}

stage=
staged_driver=
trap '
    [[ -z $staged_driver ]] || rm -f -- "$staged_driver"
    [[ -z $stage ]] || rm -rf -- "$stage"
' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

if [[ $rpm_changes == true || $driver_changes == true ]]; then
    release_url="https://github.com/ai-openshell/openshell/releases/download/v$version"
    stage=$(mktemp -d "${TMPDIR:-/tmp}/install-openshell.XXXXXX")

    manifest="$stage/openshell-checksums-sha256.txt"
    download "${manifest##*/}"
    rpm_files=()
    if [[ $rpm_changes == true ]]; then
        for package in "${packages[@]}"; do
            prefix="$package-$version-"
            asset=$(awk -v prefix="$prefix" '{ sub(/^\*/, "", $2) }
                index($2, prefix) == 1 && $2 ~ /\.x86_64\.rpm$/ { print $2 }' "$manifest")
            [[ $asset == "$prefix"* && $asset =~ ^[a-zA-Z0-9.+_~-]+\.x86_64\.rpm$ ]] || \
                die "Expected one x86_64 RPM for $package $version in the release manifest."
            download_verified "$asset"
            metadata=$(rpm -qp --queryformat '%{NAME} %{VERSION} %{ARCH}' "$stage/$asset")
            [[ $metadata == "$package $version x86_64" ]] || die "Unexpected RPM metadata for $asset."
            rpm_files+=("$stage/$asset")
        done
    fi

    if [[ $driver_changes == true ]]; then
        asset=openshell-driver-vm-x86_64-unknown-linux-gnu.tar.gz
        download_verified "$asset"
        # Extract only the expected file and stage it on the install filesystem.
        staged_driver=$(mktemp "$driver_dir/.openshell-driver-vm.XXXXXX")
        tar -xOzf "$stage/$asset" -- openshell-driver-vm >"$staged_driver"
        chmod 755 "$staged_driver"
        [[ $("$staged_driver" --version) == "openshell-driver-vm $version" ]] || \
            die "The staged VM driver did not report version $version."
    fi

    if [[ $rpm_changes == true ]]; then sudo -v; fi
    was_active=false
    if systemctl --user is-active --quiet "$service"; then
        was_active=true
        echo 'Stopping the OpenShell gateway. Sandboxes stop and restart with it; open sessions will disconnect.'
    fi
    systemctl --user stop "$service"
    if [[ $rpm_changes == true ]]; then
        if ! sudo dnf -y install -- "${rpm_files[@]}" || ! rpm -q --quiet "${packages[@]/%/-$version}"; then
            if [[ $was_active == true && $(rpm -q "${packages[@]}" 2>/dev/null) == "$previous_rpms" ]]; then
                systemctl --user start "$service" || true
            fi
            die "RPM installation did not reach $version. Rerun $0 $version after resolving the DNF error."
        fi
        systemctl --user daemon-reload
    fi
    if [[ $driver_changes == true ]]; then
        mv -fT -- "$staged_driver" "$driver"
        staged_driver=
    fi
fi

if ! systemctl --user is-active --quiet "$service"; then systemctl --user start "$service"; fi
# The user unit uses Type=exec, so starting it can return before the API is ready.
deadline=$((SECONDS + 60))
while (( SECONDS < deadline )); do
    if health=$(timeout 5s env -u OPENSHELL_GATEWAY_ENDPOINT -u OPENSHELL_GATEWAY_INSECURE \
        openshell --gateway openshell status --output json 2>/dev/null) && \
        jq -e --arg version "$version" '.status == "connected" and .version == $version' <<<"$health" >/dev/null; then
        echo "OpenShell $version is installed and the local gateway is responding."
        exit 0
    fi
    sleep 1
done
die "The local gateway did not report version $version. Check journalctl --user -u $service."
