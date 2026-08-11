# Claude Code dev container template

A reusable, project-agnostic template that runs Claude Code **inside** a Docker dev container
instead of on your host machine. Files still edit on your host (bind-mounted in), but every
command Claude runs — shell commands, package installs, git operations — executes inside the
container, and outbound network access is restricted to an allowlist.

Built on plain `ubuntu:24.04` with no language runtime, so it's a starting point for any project.

## Branches

- **`generic`** (this one, the default) — the template to start projects from. Ubuntu base, no
  general `sudo`, opt-in package registries, Claude Code from Anthropic's signed apt repo.
- **[`anthropic`](../../tree/anthropic)** — a near-verbatim mirror of Anthropic's reference dev
  container, kept as a clean baseline to diff this one against. Useful for seeing what upstream
  does differently; not meant for project use.

## Why this setup

By default Claude Code (like any terminal tool) can touch anything your user account can touch:
your whole filesystem, SSH keys, cloud credentials, browser data. Running it in a dev container
instead means:

- **Filesystem isolation** — Claude can only reach `/workspace` (this repo) and whatever else you
  explicitly mount. Your home directory, SSH keys, and other projects are not visible unless you
  mount them.
- **Network isolation** — `init-firewall.sh` applies a default-deny outbound policy and only
  allows the destinations listed in the script. Everything else is rejected.
- **Safe to use `--dangerously-skip-permissions`** — because the blast radius of an unattended
  session is contained to the container, it's reasonable to skip Claude's per-action confirmation
  prompts for long unattended runs.

This is **not bulletproof**. A malicious dependency or prompt-injected instruction can still
exfiltrate anything reachable *inside* the container — including your `~/.claude` credentials —
over an allowlisted domain, and it can rewrite any file in your bind-mounted workspace. Only point
this at repositories you trust, and don't mount host secrets like `~/.ssh` or cloud credential
files into it. See Anthropic's docs on this trade-off:
https://code.claude.com/docs/en/devcontainer

## Structure

```
.devcontainer/
  devcontainer.json              # container settings, mounts, VS Code config
  Dockerfile                     # ubuntu:24.04 + firewall tooling + Claude Code
  init-firewall.sh               # default-deny egress allowlist
  managed-settings.json.example  # optional org policy (see below)
```

## Getting started

1. Install [Docker](https://www.docker.com/) and, in VS Code, the
   [Dev Containers extension](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-containers).
2. Open this folder in VS Code. When prompted, click **Reopen in Container**
   (or `Cmd/Ctrl+Shift+P` → **Dev Containers: Reopen in Container**).
3. Once the container finishes building, open a terminal (`` Ctrl+` ``) and run:
   ```
   claude
   ```
   Follow the sign-in prompt (browser OAuth for a Claude/Anthropic Console account, or your cloud
   provider's credential chain for Bedrock/Vertex/Foundry).
4. Your `~/.claude` config lives in a named Docker volume scoped to this project
   (`claude-code-config-${devcontainerId}`), so you won't need to sign in again after a rebuild —
   only if you delete the volume.

## Using this in an existing project

To adopt the template into a repo that already exists, rather than starting fresh from it:

1. Pull in the `.devcontainer/` files, tracked so you can re-pull upstream fixes later:
   ```
   git remote add devcontainer-template <this-repo-url>
   git fetch devcontainer-template
   git checkout devcontainer-template/generic -- .devcontainer .claude/README.md
   ```
2. Add the project's toolchain in the marked block at the bottom of `Dockerfile` (see
   [Adding project-specific tools](#adding-project-specific-tools) below).
3. Uncomment the registries and add any other domains the project needs in
   `init-firewall.sh`'s `ALLOWED_DOMAINS` (see [Adjusting the firewall](#adjusting-the-firewall)).
4. If the repo already has a `.devcontainer/` or `.claude/settings.json`, merge by hand rather than
   overwriting — decide whether the no-sudo/firewalled model here is compatible with what's already
   configured.
5. Reopen in Container and sign in to Claude Code as in [Getting started](#getting-started).

## Security decisions

Three choices in here are deliberate and worth keeping if you adapt this:

- **No general `sudo`.** The `dev` user may run exactly one command as root:
  `/usr/local/bin/init-firewall.sh`, via a `NOPASSWD` rule scoped to that path. This matters —
  `mcr.microsoft.com/devcontainers/base` images grant their default user passwordless sudo for
  *everything*, which means anything running in the container can `sudo iptables -F` and delete the
  firewall. The script itself is root-owned and not writable by `dev`, so it can't be edited into a
  root shell.
- **`ubuntu:24.04` rather than a devcontainer base image or `node:20`.** Claude Code ships as a
  self-contained native binary and does not use Node at runtime, so a Node base image adds a
  toolchain and a few hundred MB for nothing. Starting from plain Ubuntu also means no
  preconfigured user, sudo policy, or shell framework arrives without you asking for it.
- **Claude Code from Anthropic's signed apt repository.** No `curl | bash`, no npm, no Node. The
  Dockerfile verifies the release signing key's fingerprint before trusting the repo, so the build
  fails loudly if the served key isn't Anthropic's.

Known limits of the firewall, so they're not a surprise:

- Outbound DNS (port 53) is unrestricted, because the allowlist is built by resolving names. DNS
  remains a low-bandwidth exfiltration channel.
- The allowlist is resolved once at container start. If an allowlisted service rotates to new IPs
  mid-session, it goes dark until you restart the container or re-run the script.
- GitHub is allowed as its full published CIDR range, which is broad by nature — anything you can
  push to is a place data can go.

## Adjusting the firewall

Edit the `ALLOWED_DOMAINS` array in `.devcontainer/init-firewall.sh`, then restart the container
(or re-run `sudo /usr/local/bin/init-firewall.sh`). The script re-runs on every container start
via `postStartCommand`, since iptables rules don't survive a restart.

Package registries (npm, PyPI, Go, crates.io) are **commented out by default** so each project
opts into its own supply chain — uncomment the ones you need. GitHub is allowed via its published
CIDR ranges; set `ALLOW_GITHUB=false` in the script to drop it.

Note that the firewall does **not** apply during `docker build`, only at container start, so
Dockerfile install steps have unrestricted network access.

If you don't want network restrictions at all, delete `postStartCommand`/`waitFor` from
`devcontainer.json`, drop the `NET_ADMIN`/`NET_RAW` entries from `runArgs`, and remove
`init-firewall.sh` and its `COPY`/sudoers step from the Dockerfile.

## Running unattended (`--dangerously-skip-permissions`)

Claude Code refuses this flag when running as root, which is why `remoteUser` is the non-root
`dev` user. With the firewall in place, running:
```
claude --dangerously-skip-permissions
```
lets Claude work through multi-step tasks without stopping for approval on every command, while
confining what it can reach. Consider
[auto mode](https://code.claude.com/docs/en/permission-modes#eliminate-prompts-with-auto-mode)
instead if you want fewer prompts without fully disabling safety review.

## Enforcing policy for a team

To stop engineers from bypassing these protections, copy `managed-settings.json.example` to
`managed-settings.json`, adjust it, and add to the Dockerfile:
```dockerfile
RUN mkdir -p /etc/claude-code
COPY managed-settings.json /etc/claude-code/managed-settings.json
```
Claude Code reads `/etc/claude-code/managed-settings.json` at the highest precedence in its
settings hierarchy. Note that anyone with write access to this repo can edit that file back out —
for policy engineers truly can't bypass, deliver it via
[server-managed settings](https://code.claude.com/docs/en/server-managed-settings) or your MDM
instead.

## Adding project-specific tools

Add install steps to `.devcontainer/Dockerfile` — there's a marked block at the bottom with a
commented example. The image ships only what the firewall and Claude Code need, plus `git`,
`curl` and `less`; language runtimes, linters and CLIs are yours to add. Rebuild the container
after editing.

## Reference

- Anthropic's dev container docs: https://code.claude.com/docs/en/devcontainer
- Network access requirements: https://code.claude.com/docs/en/network-config#network-access-requirements
- Anthropic's own reference container, mirrored on the [`anthropic`](../../tree/anthropic) branch:
  https://github.com/anthropics/claude-code/tree/main/.devcontainer
- Dev Containers spec: https://containers.dev/
