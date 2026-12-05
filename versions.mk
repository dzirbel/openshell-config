# Base images. Distro packages follow the repositories for their base image.
UBUNTU_IMAGE := docker.io/library/ubuntu:24.04
FEDORA_IMAGE := registry.fedoraproject.org/fedora:43

# Shared JDK for Kotlin/JVM and Android.
JDK_MAJOR := 21
JDK_HOME := /usr/lib/jvm/java-$(JDK_MAJOR)-openjdk-amd64

# Android SDK. Google identifies the command-line tools 23.0 archive by build ID.
ANDROID_API_LEVEL := 36
ANDROID_BUILD_TOOLS_VERSION := 36.0.0
ANDROID_COMMAND_LINE_TOOLS_BUILD := 15859902
ANDROID_COMMAND_LINE_TOOLS_URL := https://dl.google.com/android/repository/commandlinetools-linux-$(ANDROID_COMMAND_LINE_TOOLS_BUILD)_latest.zip
ANDROID_COMMAND_LINE_TOOLS_SHA256 := 4e4c464f145a7512b57d088ac6c278c03c9eea610886b35a5e0804e74eedf583

# Harness downloads for Linux x86-64. Update each release and checksum together.
CODEX_VERSION := 0.172.0
CODEX_URL := https://github.com/openai/codex/releases/download/rust-v$(CODEX_VERSION)/codex-package-x86_64-unknown-linux-musl.tar.gz
CODEX_SHA256 := 63e3b00065ed7f62166d0522e17f663cb866a31d80d03e63365482ed34a1d991

CLAUDE_VERSION := 2.1.334
CLAUDE_URL := https://downloads.claude.ai/claude-code-releases/$(CLAUDE_VERSION)/linux-x64/claude.zst
CLAUDE_SHA256 := 6e9a33ea03db155d11eeb65ce30ae18067247dc47115499cbc1c3fd769759b35

ANTIGRAVITY_VERSION := 1.5.21-6662629461196800
ANTIGRAVITY_URL := https://storage.googleapis.com/antigravity-public/antigravity-cli/$(ANTIGRAVITY_VERSION)/linux-x64/cli_linux_x64.tar.gz
ANTIGRAVITY_SHA512 := bc704c0539f15dcf6f9b0661a68a2a5c18d63ef5e87061b677200e0c2f44cb93ab8920fd3db609cd54b061559620734955112fdc64900ddaa7c48ad621dc06ae

OPENCODE_VERSION := 2.4.3
OPENCODE_URL := https://registry.npmjs.org/@opencode/cli-linux-x64-baseline/-/cli-linux-x64-baseline-$(OPENCODE_VERSION).tgz
OPENCODE_SHA512 := 88d7d1ad13f11e4388213264cccf732b76efa7452d19558a4f8e62b0e28065d44de1e6cd58abfaa7af11fcccb17ce82e1d0f9582ae7d566b80dbe100e2ca7c2c
OPENCODE_MODEL := openrouter/moonshotai/kimi-k3

# Target OpenShell release (also used for the imported OpenRouter profile).
OPENSHELL_VERSION := 0.1.11
OPENROUTER_PROFILE_VERSION := v$(OPENSHELL_VERSION)
OPENROUTER_PROFILE := https://raw.githubusercontent.com/ai-openshell/openshell/$(OPENROUTER_PROFILE_VERSION)/providers/openrouter.yaml
