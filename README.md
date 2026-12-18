# OpenShell configuration

My custom OpenShell configuration, scripts, and orchestration.

Code is generally AI-written, but closely reviewed and documentation is always hand-written.

## Goals

- Use a wide variety of AI models (subscriptions, API, local) and harnesses with their processes and tools confined within the OpenShell sandboxes.
- Use a wide variety of GUI harnesses on the main system ("client"); easily SSH into any TUI harness hosted in an OpenShell sandbox.
- Tight and explicit control over network requests made by agents.
- Isolated and minimal development environments in the sandboxes, e.g. no Gradle daemon overlaps or shared dependency caches.
- Sandboxes are easy to recreate and preserve working state, although losing some build/dependency caches is acceptable.
- Easy and local code handoffs from agent sandboxes to the main system for review and finalization.
- Very limited access and credentials by agents, e.g. by default no write access to my git repositories.
- Keep configuration as minimal as possible; use out-of-the-box or community setup whenever possible.
- Possible to still use harnesses on the main system, e.g. for this repository itself or to aid in system configuration.

## Usage

All `make` commands accept arguments, which can be passed in the form e.g. `make build HARNESS=codex`. If not specified interactive pickers will be used.

#### One-time setup
- Install OpenShell, Podman, GNU Make, Git, and OpenSSH; make sure the default `openshell` gateway is set up
- Run `make install` or manually:
    - Add `Include </absolute/path/to/openshell-config>/.openshell/ssh/*.conf` to the top of `~/.ssh/config`
    - Create `git` aliases; running from this directory:
        - `git config --global alias.sandbox-checkout '!"'"$(pwd -P)"'/scripts/sandbox-checkout.sh"'`: `git sandbox-checkout` creates a named git remote for a repository within a sandbox
        - `git config --global alias.sandbox-rebase '!"'"$(pwd -P)"'/scripts/sandbox-rebase.sh"'`: `git sandbox-rebase` rebases a given remote branch on top of the local `master` and pushes it with a lease; conflicts are resolved in a temporary local worktree
        - `git config --global alias.sandbox-push '!"'"$(pwd -P)"'/scripts/sandbox-push.sh"'`: `git sandbox-push` pushes (forced with lease) the current branch or a given branch to all `sandbox-*` remotes
        - `git config --global alias.sandbox-switch '!"'"$(pwd -P)"'/scripts/sandbox-switch.sh"'`: `git sandbox-switch` checks out a branch in the sandbox, to move an agent to it (and allow deleting old branches)
    - Copy Sublime Merge configuration:
        - `mkdir -p "$HOME/.config/sublime-merge/Packages/User"`
        - `cp -i -- 'sublime-merge/Remote Branch.sublime-menu' "$HOME/.config/sublime-merge/Packages/User/"`
        - `cp -i -- 'sublime-merge/Branch.sublime-menu' "$HOME/.config/sublime-merge/Packages/User/"`
- To use OpenRouter-backed harnesses like OpenCode export `OPENROUTER_API_KEY` on the client and run `make provider-init` (once per OpenShell workspace if you are using more than just the `default`). Defaults to Kimi K3.

#### Sandbox management
- `make build`: builds an OCI image with `podman` with the given `HARNESS` and `TOOLCHAIN`
- `make create`: creates an OpenShell sandbox from the `make build` image with the given `HARNESS` and `TOOLCHAIN` options (and optional `SANDBOX` name, default `$HARNESS-dev`) and publishes its SSH configuration
- `make ssh-config`: regenerates a sandbox's SSH configuration file from `openshell` into `.openshell/ssh/<sandbox>.conf` (in this directory)
- `make recreate`: recreate the given `SANDBOX` (with `HARNESS` and `TOOLCHAIN` specifications), preserving its `/sandbox` directory; mainly used to apply new VM configuration options or update harnesses/dependencies
    - Providers are reattached and the SSH entry is regenerated as well
    - Applies the OpenShell policy built from the repository, overriding any live approvals of the sandbox
    - Excludes common build/cache directories like `~/.cache`
- `make restart-all`: `openshell sandbox restart` for all sandboxes (excluding stopped/suspended)
- `make recreate-all`: `make recreate` for all sandboxes
- `make list`: list sandboxes; `openshell sandbox list` alias
- `podman images`: list built OCI images; may be removed with `podman image prune -a` after `make create`
- `openshell sandbox get NAME`: show sandbox details
- `openshell sandbox start|stop NAME`: start or stop a sandbox to free resources while preserving its filesystem and configuration
- `openshell sandbox delete NAME`: deletes a sandbox and its workspace

#### Policy management
- `make policy`: prints the generated sandbox policy for a given `HARNESS` and `TOOLCHAIN`
- `make policy-check`: validate the generated policy for a given `HARNESS` and `TOOLCHAIN`
- `make policy-apply`: applies the generated policy for a given `HARNESS` and `TOOLCHAIN` to the given `SANDBOX`, discarding its sandbox-specific approvals (provider-supplied rules will persist)
    - Only network changes can be reloaded, changes to `filesystem_policy` or `landlock` require `make recreate` to be applied
- `openshell policy get NAME --base`: show the live base policy, for comparison with `make policy`
- `openshell policy get NAME --full`: show the full effective policy, including provider-added rules

#### Authentication
- `make login`: authenticates the given `SANDBOX` for the given `HARNESS`:
    - Codex: starts the ChatGPT device-code flow
    - Claude: starts the Claude account sign-in flow
    - Antigravity: runs `agy` via SSH, which prompts for login if needed; also requires `WORKDIR`
    - OpenCode: prints OpenRouter setup instructions; see above
- `make status`: shows authentication state of the given `SANDBOX` for the given `HARNESS`:
    - Codex/Claude: prints live sign-in status
    - Antigravity: prints sandbox details; `agy` does not expose sign-in state
    - OpenCode: show attached OpenShell providers (does not validate the API key itself)
- `make attach|detach`: attaches/detaches a given `PROVIDER` (default `openrouter`) to the given `SANDBOX`
    - `make create` with `HARNESS=opencode` automatically attaches the `openrouter` provider

#### Development
- `make shell`: open a Bash shell into the given `SANDBOX` at the given `WORKDIR` (default `/sandbox/project`)
- `make tui`: open a TUI session in the given `SANDBOX` for the given `HARNESS` at the given `WORKDIR`
- `make serve`: start an OpenCode server at a given `PORT` (default `49374`) inside a given `SANDBOX` at a given `WORKDIR`; used with `make forward`
- `make forward`: forward the given `PORT` (default `49374`) of a given `SANDBOX`; used with `make serve`
- `git sandbox-checkout <sandbox> [<branch> [<workdir>]]`: clone the current git repository to the given `<sandbox>`, creating a remote named `sandbox-<sandbox>` on the host associated with it
    - pass a second `<branch>` argument to check out a particular branch; defaults to the current branch on the host
    - pass a third `<workdir>` argument to check out at a particular location in the sandbox; defaults to `/sandbox/project/<host-project-directory>`
    - use `git push <remote> <branch>` to push updated state to the sandbox
    - use `git fetch --prune <remote>` to fetch the sandbox state on the host; inspect with `git log`, `git diff`, etc.
    - pull sandbox state into a local worktree for review via e.g. `git worktree add --no-track -b <branch> ../my-project-review sandbox-<sandbox>/<branch>`
- `git sandbox-push`: push the current branch to all sandboxes, usually to bring in new changes to `master`
- `git sandbox-rebase`: rebase a sandbox branch on top of the local `master`, to update in-flight agent work
- `git sandbox-switch`: check out a branch in the sandbox, to update in-flight agent work and switch off of finished/abandoned branches

## Support

- Sandbox harnesses: Codex, Claude, Antigravity, OpenCode
- Client interfaces:
    - TUI harnesses are accessed via `make tui`
    - Codex Desktop: plain SSH connection via Settings > Connections > SSH | \[[docs](https://learn.chatgpt.com/docs/remote-connections)\]
    - Claude Desktop: WIP, installs a guest helper over SSH/SFTP | \[[docs](https://code.claude.com/docs/en/desktop#ssh-sessions)\]
    - Antigravity App: WIP, "Connect to SSH Host"; installs a server in the sandbox and uses SSH TCP forwarding | \[[docs](https://antigravity.google/docs/ssh)\]
    - OpenCode: WIP, uses a forwarded HTTP server | \[[docs](https://opencode.ai/docs/cli/web)\]
- Toolchains:
    - `plain`: Alpine 3.25
    - `kotlin-jvm`: Alpine 3.25 with JDK 21
    - `android`: `kotlin-jvm` plus Android SDK 37.0
    - `plasma`: Fedora 45 with Plasma 6 and developer tools

## Architecture

- `Makefile`: main entrypoint to user commands, often delegating to `openshell`
- `images/Containerfile`: defines the OCI container image built by `podman` and used by OpenShell as the VM source; `TOOLCHAIN` and `HARNESS` arguments determine its contents
- `policies/`: OpenShell policy YAML fragments
    - `harness/` contains specifics for particular sandbox harnesses, e.g. allowing Codex access to `auth.openai.com`
    - `toolchain/` contains configurations for particular development environments, e.g. Android allowing `java` access to Maven downloads
- `scripts/`: bash scripts

## Fedora setup

OpenShell is installed via RPMs and the VM driver downloaded from https://github.com/ai-openshell/openshell releases; installation and upgrading on Fedora is automated via `scripts/install-openshell.sh <version>`.

Documenting my suite of AI tools on Fedora and their installation path (my preference is DNF > Brew > Custom):
- OpenAI:
    - GUI: ChatGPT desktop via official `chatgpt` DNF package
    - CLI: `codex` via Homebrew `codex` cask
- Anthropic:
    - GUI: Claude Desktop via Ubuntu 24.04 Distrobox exported app from the official APT package
    - CLI: `claude` via official `claude-code` DNF package
- Google:
    - GUI: Antigravity App tarball extracted to `/opt`, custom desktop launcher
    - CLI: `agy` via Homebrew `antigravity-cli` cask
- Microsoft:
    - CLI: `copilot` via Homebrew `copilot-cli` cask
- xAI:
    - CLI: `grok` via Homebrew `grok-build` cask
- OpenCode:
    - GUI: OpenCode Desktop via Homebrew `opencode-desktop` cask
    - CLI: `opencode` via Homebrew `opencode-v2` formula
- Cursor:
    - GUI: Cursor via official `cursor` DNF package
- Herdr:
    - GUI: Herdr via official install script

## TODOs

- Consider removing Make `list`, `policy`, `policy-check`, `attach`, `detach`
- `make check` or similar to run tests, verify dependencies are installed, etc.
- Combine/simplify `make serve` and `make forward`?
- Diff of live vs. repo policies
- Sandbox-wide `AGENTS.md` files or other instructions/context on the env and workflow
- Codex "X/5 Reconnecting" on the first prompt of each session
- Claude datadog network requests
