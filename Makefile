ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST))))
include $(ROOT)/versions.mk

SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
.ONESHELL:
# GNU Make only gives one running recipe access to terminal input.
.NOTPARALLEL:

STATE := $(ROOT)/.openshell
# OpenShell 0.1.11 still rejects IPv4-mapped IPv6 loopback binds used by Java.
JDK_TOOL_OPTIONS := -Djava.net.preferIPv4Stack=true
IMAGE_BUILD_ARGS := ALPINE_IMAGE FEDORA_IMAGE JDK_MAJOR JDK_HOME JDK_TOOL_OPTIONS \
    ANDROID_API_LEVEL ANDROID_BUILD_TOOLS_VERSION \
    ANDROID_COMMAND_LINE_TOOLS_URL ANDROID_COMMAND_LINE_TOOLS_SHA256 \
    CODEX_URL CODEX_SHA256 ANTIGRAVITY_URL ANTIGRAVITY_SHA512 OPENCODE_MODEL

# A suffix like :new chooses the prompt source. @harness and @!harness
# make an option conditional on the harness selected earlier in the list.
# Make exports command-line assignments and inherited environment variables.
define options
source "$(ROOT)/scripts/make-options.sh"
source "$(ROOT)/scripts/toolchains.sh"
resolve_options $($@.options)
endef

define prepare_policy
policy="$(STATE)/policy/$$HARNESS-$$TOOLCHAIN.yaml"
(
    mkdir -p -- "$(STATE)/policy"
    temporary=$$(mktemp "$$policy.XXXXXX")
    trap 'rm -f -- "$$temporary"' EXIT
    inputs=("$(ROOT)/policies/base.yaml")
    harness_fragment="$(ROOT)/policies/harness/$$HARNESS.yaml"
    [[ ! -f $$harness_fragment ]] || inputs+=("$$harness_fragment")
    if uses_jvm "$$TOOLCHAIN"; then
        inputs+=("$(ROOT)/policies/toolchain/jvm.yaml")
    fi
    toolchain_fragment="$(ROOT)/policies/toolchain/$$TOOLCHAIN.yaml"
    [[ ! -f $$toolchain_fragment ]] || inputs+=("$$toolchain_fragment")
    sed 's|__JDK_HOME__|$(JDK_HOME)|g' "$${inputs[@]}" >"$$temporary"
    if ! cmp -s -- "$$temporary" "$$policy"; then
        mv -fT -- "$$temporary" "$$policy"
    fi
)
endef

define create_flags
create_flags=(--label "harness=$$HARNESS" --label "toolchain=$$TOOLCHAIN")
if [[ $$TOOLCHAIN == android ]]; then
    create_flags+=(--env ANDROID_HOME=/opt/android-sdk --env ANDROID_USER_HOME=/sandbox/.android)
fi
if uses_jvm "$$TOOLCHAIN"; then
    # Include explicit values for runtimes that do not inherit all image env.
    create_flags+=(--env "JAVA_HOME=$(JDK_HOME)" --env "JAVA_TOOL_OPTIONS=$(JDK_TOOL_OPTIONS)")
    create_flags+=(--detach -- /bin/bash -ec '/usr/local/bin/openshell-java-trust && exec /bin/sleep infinity')
else
    create_flags+=(--detach -- /bin/sleep infinity)
fi
endef

define print_group
echo
echo '$(1)'
$(foreach command,$(2), \
    print_options $(command) $($(command).options); \
    $(if $($(command).help),printf '    %s\n' '$($(command).help)';))
endef

.DEFAULT_GOAL := help
help:
	@source "$(ROOT)/scripts/make-options.sh"
	echo 'Usage: make TARGET [OPTION=value ...]'
	echo
	print_options help
	$(call print_group,One-time setup,$(setup_commands))
	$(call print_group,Sandbox management,$(sandbox_commands))
	$(call print_group,Policy management,$(policy_commands))
	$(call print_group,Authentication,$(auth_commands))
	$(call print_group,Development,$(development_commands))
	echo
	echo 'HARNESS, WORKDIR, and PORT are required when not using an interactive terminal.'

# One-time setup
setup_commands := install provider-init

install.help := Checks dependencies, then offers the gateway image pin, SSH include, Git aliases, and Sublime Merge menus, asking before each change.
install:
	@OPENSHELL_VERSION='$(OPENSHELL_VERSION)' VM_BOOTSTRAP_IMAGE='$(VM_BOOTSTRAP_IMAGE)' \
		"$(ROOT)/scripts/install.sh"

provider-init.options := PROVIDER:new
provider-init.help := Uses OPENROUTER_API_KEY from the environment or prompts for it without echo in a terminal.
provider-init:
	@api_key=$${OPENROUTER_API_KEY:-}
	if [[ -z $$api_key && -t 0 ]]; then
	    IFS= read -rs -p 'OpenRouter API key: ' api_key || api_key=
	    printf '\n' >&2
	fi
	if [[ -z $$api_key ]]; then
	    echo 'OpenRouter API key is required. Set OPENROUTER_API_KEY or enter it at the terminal prompt.' >&2
	    exit 2
	fi
	$(options)
	openshell profile import --url "$(OPENROUTER_PROFILE)"
	OPENROUTER_API_KEY="$$api_key" openshell provider create --name "$$PROVIDER" --type openrouter --from-existing

# Sandbox management
sandbox_commands := build create ssh-config restart-all recreate recreate-all restore list

build.options := HARNESS TOOLCHAIN IMAGE
build:
	@$(options)
	libc=$$(toolchain_libc "$$TOOLCHAIN")
	if [[ $$libc == glibc ]]; then
	    claude_url='$(CLAUDE_GLIBC_URL)'
	    claude_sha256='$(CLAUDE_GLIBC_SHA256)'
	    opencode_url='$(OPENCODE_GLIBC_URL)'
	    opencode_sha512='$(OPENCODE_GLIBC_SHA512)'
	else
	    claude_url='$(CLAUDE_MUSL_URL)'
	    claude_sha256='$(CLAUDE_MUSL_SHA256)'
	    opencode_url='$(OPENCODE_MUSL_URL)'
	    opencode_sha512='$(OPENCODE_MUSL_SHA512)'
	fi
	# Refresh the base image tags, which upstream rebuilds for distro updates.
	podman build --pull=newer --skip-unused-stages=true --file "$(ROOT)/images/Containerfile" \
		--build-arg "HARNESS=$$HARNESS" --build-arg "TOOLCHAIN=$$TOOLCHAIN" \
		--build-arg "CLAUDE_URL=$$claude_url" --build-arg "CLAUDE_SHA256=$$claude_sha256" \
		--build-arg "OPENCODE_URL=$$opencode_url" --build-arg "OPENCODE_SHA512=$$opencode_sha512" \
		$(foreach arg,$(IMAGE_BUILD_ARGS),--build-arg "$(arg)=$($(arg))") \
		--tag "$$IMAGE" "$(ROOT)/images"

create.options := HARNESS TOOLCHAIN SANDBOX:new IMAGE PROVIDER@opencode
create:
	@$(options)
	provider_flags=()
	if [[ $$HARNESS == opencode && -n $$PROVIDER ]]; then
	    provider_flags+=(--provider "$$PROVIDER")
	fi
	$(create_flags)
	$(prepare_policy)
	"$(ROOT)/scripts/ssh-config.sh" check "$$SANDBOX"
	openshell sandbox create --name "$$SANDBOX" --from "$$IMAGE" --policy "$$policy" \
		--approval-mode manual --no-auto-providers "$${provider_flags[@]}" "$${create_flags[@]}"
	if uses_jvm "$$TOOLCHAIN"; then
	    openshell sandbox exec "$$SANDBOX" --no-tty --no-login-shell -- /usr/local/bin/openshell-java-trust
	fi
	"$(ROOT)/scripts/ssh-config.sh" publish "$$SANDBOX" "$(STATE)/ssh/$$SANDBOX.conf" "$$HARNESS"

ssh-config.options := SANDBOX
ssh-config:
	@$(options)
	"$(ROOT)/scripts/ssh-config.sh" publish "$$SANDBOX" "$(STATE)/ssh/$$SANDBOX.conf"

restart-all.help := Stops and starts every sandbox that is not stopped or suspended, e.g. after a gateway restart leaves them in Error.
restart-all:
	@source "$(ROOT)/scripts/make-options.sh"
	listing=$$(list_sandboxes)
	failed=()
	while IFS=$$'\x1f' read -r name phase _; do
	    [[ -n $$name ]] || continue
	    if is_parked_phase "$$phase"; then
	        echo "Skipping $$name ($$phase)."
	        continue
	    fi
	    echo "Restarting $$name ($$phase)..."
	    if ! { openshell sandbox stop "$$name" && openshell sandbox start "$$name"; }; then
	        failed+=("$$name")
	    fi
	done <<<"$$listing"
	if (( $${#failed[@]} )); then
	    echo "Failed to restart: $${failed[*]}" >&2
	    exit 1
	fi

recreate.options := HARNESS TOOLCHAIN SANDBOX IMAGE
restore.options := HARNESS TOOLCHAIN SANDBOX:pending IMAGE
recreate restore:
	@$(options)
	$(prepare_policy)
	$(create_flags)
	"$(ROOT)/scripts/recreate.sh" "$@" "$$SANDBOX" "$$IMAGE" "$$policy" \
		"$(STATE)/ssh/$$SANDBOX.conf" "$$HARNESS" "$$TOOLCHAIN" "$${create_flags[@]}"

recreate-all.help := Runs make recreate on every labeled sandbox with its own default image, one at a time, stopping at the first failure.
recreate-all:
	@source "$(ROOT)/scripts/make-options.sh"
	source "$(ROOT)/scripts/toolchains.sh"
	listing=$$(list_sandboxes)
	pending=$$(pending_sandboxes)
	plan=()
	problems=()
	while IFS=$$'\x1f' read -r SANDBOX phase HARNESS TOOLCHAIN; do
	    [[ -n $$SANDBOX ]] || continue
	    if [[ -z $$HARNESS || -z $$TOOLCHAIN ]]; then
	        echo "Skipping $$SANDBOX: it has no harness and toolchain labels. Use make recreate for it." >&2
	        continue
	    fi
	    IMAGE="localhost/openshell-$$HARNESS:$$TOOLCHAIN"
	    if grep -Fxq -- "$$SANDBOX" <<<"$$pending"; then
	        problems+=("$$SANDBOX has an interrupted migration. Run make restore SANDBOX=$$SANDBOX first.")
	    elif ! podman image exists "$$IMAGE"; then
	        problems+=("$$SANDBOX needs $$IMAGE. Run make build HARNESS=$$HARNESS TOOLCHAIN=$$TOOLCHAIN first.")
	    fi
	    plan+=("$$SANDBOX"$$'\x1f'"$$phase"$$'\x1f'"$$HARNESS"$$'\x1f'"$$TOOLCHAIN"$$'\x1f'"$$IMAGE")
	done <<<"$$listing"
	if (( $${#problems[@]} )); then
	    printf '%s\n' "$${problems[@]}" >&2
	    echo 'No sandbox was changed.' >&2
	    exit 1
	fi
	if (( ! $${#plan[@]} )); then
	    echo 'No labeled sandboxes to recreate.'
	    exit 0
	fi
	echo 'Sandboxes to recreate:'
	for row in "$${plan[@]}"; do
	    IFS=$$'\x1f' read -r SANDBOX phase _ _ IMAGE <<<"$$row"
	    printf '  %s (%s) from %s\n' "$$SANDBOX" "$$phase" "$$IMAGE"
	done
	if [[ -t 0 ]]; then
	    IFS= read -r -p "Recreate $${#plan[@]} sandboxes? [y/N] " answer || answer=
	    [[ $$answer == [yY]* ]] || exit 1
	fi
	for index in "$${!plan[@]}"; do
	    IFS=$$'\x1f' read -r SANDBOX phase HARNESS TOOLCHAIN IMAGE <<<"$${plan[index]}"
	    printf '\n[%d/%d] Recreating %s...\n' "$$((index + 1))" "$${#plan[@]}" "$$SANDBOX"
	    $(prepare_policy)
	    $(create_flags)
	    if ! "$(ROOT)/scripts/recreate.sh" recreate "$$SANDBOX" "$$IMAGE" "$$policy" \
	        "$(STATE)/ssh/$$SANDBOX.conf" "$$HARNESS" "$$TOOLCHAIN" "$${create_flags[@]}"; then
	        remaining=()
	        for row in "$${plan[@]:index + 1}"; do
	            remaining+=("$${row%%$$'\x1f'*}")
	        done
	        (( ! $${#remaining[@]} )) || echo "Not attempted: $${remaining[*]}" >&2
	        exit 1
	    fi
	    if is_parked_phase "$$phase"; then
	        echo "Stopping $$SANDBOX again, as it was $$phase before."
	        openshell sandbox stop "$$SANDBOX"
	    fi
	done

list:
	openshell sandbox list

# Policy management
policy_commands := policy policy-check policy-apply

policy.options := HARNESS TOOLCHAIN
policy-check.options := $(policy.options)
policy policy-check:
	@$(options)
	$(prepare_policy)
	if [[ $@ == policy ]]; then
	    cat "$$policy"
	else
	    openshell policy lint "$$policy"
	fi

policy-apply.options := HARNESS TOOLCHAIN SANDBOX
policy-apply:
	@$(options)
	$(prepare_policy)
	openshell policy set "$$SANDBOX" --policy "$$policy" --wait

# Authentication
auth_commands := login status attach detach

login.options := HARNESS SANDBOX@!opencode WORKDIR@antigravity
login:
	@$(options)
	case $$HARNESS in
	    codex) openshell sandbox exec "$$SANDBOX" --tty -- codex login --device-auth ;;
	    claude) openshell sandbox exec "$$SANDBOX" --tty -- claude auth login --claudeai ;;
	    antigravity)
	        # Google's login selects its copy/paste flow in an SSH session.
	        "$(ROOT)/scripts/ssh-config.sh" agy "$$SANDBOX" "$(STATE)/ssh/$$SANDBOX.conf" "$$WORKDIR"
	        ;;
	    opencode) echo 'OpenCode uses the attached OpenRouter provider. See make provider-init and make attach.' ;;
	esac

status.options := HARNESS SANDBOX
status:
	@$(options)
	case $$HARNESS in
	    codex) openshell sandbox exec "$$SANDBOX" -- codex login status ;;
	    claude) openshell sandbox exec "$$SANDBOX" -- claude auth status ;;
	    antigravity) openshell sandbox get "$$SANDBOX" ;;
	    opencode) openshell sandbox provider list "$$SANDBOX" ;;
	esac

attach.options := SANDBOX PROVIDER
detach.options := $(attach.options)
attach detach:
	@$(options)
	openshell sandbox provider "$@" "$$SANDBOX" "$$PROVIDER" --wait

# Development
development_commands := shell tui serve forward

shell.options := SANDBOX WORKDIR
shell:
	@$(options)
	openshell sandbox exec "$$SANDBOX" --tty --workdir "$$WORKDIR" -- /bin/bash

tui.options := HARNESS SANDBOX WORKDIR
tui:
	@$(options)
	case $$HARNESS in
	    codex) command=(codex --no-daemon) ;;
	    claude) command=(claude) ;;
	    opencode) command=(opencode --standalone) ;;
	    antigravity)
	        exec "$(ROOT)/scripts/ssh-config.sh" agy "$$SANDBOX" "$(STATE)/ssh/$$SANDBOX.conf" "$$WORKDIR"
	        ;;
	esac
	openshell sandbox exec "$$SANDBOX" --tty --workdir "$$WORKDIR" -- "$${command[@]}"

serve.options := SANDBOX WORKDIR PORT
# Start the server in one terminal and the loopback-only forward in a second.
serve:
	@$(options)
	openshell sandbox exec "$$SANDBOX" --no-tty --workdir "$$WORKDIR" -- \
		opencode serve --hostname 127.0.0.1 --port "$$PORT"

forward.options := SANDBOX PORT
forward:
	@$(options)
	openshell forward start "127.0.0.1:$$PORT" "$$SANDBOX"

.PHONY: help $(setup_commands) $(sandbox_commands) $(policy_commands) \
    $(auth_commands) $(development_commands)
