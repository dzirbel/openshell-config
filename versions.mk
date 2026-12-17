# Base images. Distro packages follow the repositories for their base image.
ALPINE_IMAGE := docker.io/library/alpine:3.25
FEDORA_IMAGE := registry.fedoraproject.org/fedora:45

# Shared JDK for Kotlin/JVM and Android.
JDK_MAJOR := 21
JDK_HOME := /usr/lib/jvm/java-$(JDK_MAJOR)-openjdk

# Android SDK. Google identifies the command-line tools 24.0 archive by build ID.
# API 37 and later name the platform package with its minor version.
ANDROID_API_LEVEL := 37.0
ANDROID_BUILD_TOOLS_VERSION := 37.0.0
ANDROID_COMMAND_LINE_TOOLS_BUILD := 17093898
ANDROID_COMMAND_LINE_TOOLS_URL := https://dl.google.com/android/repository/commandlinetools-linux-$(ANDROID_COMMAND_LINE_TOOLS_BUILD)_latest.zip
ANDROID_COMMAND_LINE_TOOLS_SHA256 := c71a5ad028f8cd0ed744b0876beb0007f93d082a7ba3e215685bb2b6420da9d3

# Harness downloads for Linux x86-64. Update each release and checksum together.
CODEX_VERSION := 0.178.0
CODEX_URL := https://github.com/openai/codex/releases/download/rust-v$(CODEX_VERSION)/codex-package-x86_64-unknown-linux-musl.tar.gz
CODEX_SHA256 := 493626d618ba486c9322d273f475d28ab55d45301c4827f148b702a39377a84d

CLAUDE_VERSION := 2.1.345
CLAUDE_MUSL_URL := https://downloads.claude.ai/claude-code-releases/$(CLAUDE_VERSION)/linux-x64-musl/claude.zst
CLAUDE_MUSL_SHA256 := 6d4f6ca9c8939bf4bedb5c03b218b4e51cced88abd36822d6b0847a70cae4f90
CLAUDE_GLIBC_URL := https://downloads.claude.ai/claude-code-releases/$(CLAUDE_VERSION)/linux-x64/claude.zst
CLAUDE_GLIBC_SHA256 := 6a14abf06806ea602b4c4d21f876d2c3cb5af0f8e1959b9e53db774283db6e5c

ANTIGRAVITY_VERSION := 1.6.0-6289397793030144
ANTIGRAVITY_URL := https://storage.googleapis.com/antigravity-public/antigravity-cli/$(ANTIGRAVITY_VERSION)/linux-x64-musl/cli_linux_x64_musl.tar.gz
ANTIGRAVITY_SHA512 := 4d24a41fa3bad8db9d303969db2004d6bd5bc9392747c27d8fe739f048fc59ffade4c66ab97ae84814b07de8d66ebd1cf97a07b1e084655532da2487ae6c3fbc

OPENCODE_VERSION := 2.6.3
OPENCODE_MUSL_URL := https://registry.npmjs.org/@opencode/cli-linux-x64-baseline-musl/-/cli-linux-x64-baseline-musl-$(OPENCODE_VERSION).tgz
OPENCODE_MUSL_SHA512 := 6822077b601dfcf3f170e1b5f5aca9cedb76d1920726ce8a8ee127fcc846d4a93f57d4abe6e267312ec742912ecc642f55a482b61714d67581598f6a95056045
OPENCODE_GLIBC_URL := https://registry.npmjs.org/@opencode/cli-linux-x64-baseline/-/cli-linux-x64-baseline-$(OPENCODE_VERSION).tgz
OPENCODE_GLIBC_SHA512 := dee07689c6c5fd48c36ee996e0386c67086660871c5cb90d2079b53ff64ad00c9846239da8ed357b425086223e296468ca0d866a4050b2e70f7fef64aa8054fa
OPENCODE_MODEL := openrouter/moonshotai/kimi-k3

# Target OpenShell release (also used for the imported OpenRouter profile).
# 0.1.12 is the last core release with Fedora RPMs and a standalone VM driver.
OPENSHELL_VERSION := 0.1.12
OPENROUTER_PROFILE_VERSION := v$(OPENSHELL_VERSION)
OPENROUTER_PROFILE := https://raw.githubusercontent.com/ai-openshell/openshell/$(OPENROUTER_PROFILE_VERSION)/providers/openrouter.yaml

# Guest root disk image the VM driver boots sandboxes from (ubuntu:26.04). The
# digest pin lets the gateway start sandboxes from its cache, without registry
# access during boot. make install writes it to a gateway drop-in.
VM_BOOTSTRAP_IMAGE := nvcr.io/nvidia/base/ubuntu@sha256:a2172e9cbe9328f5dd76a2c1cd28a9ef14623651726f5272113ac28a599ecb55
