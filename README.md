# Claude Code dev container — Anthropic reference

This branch tracks [Anthropic's official dev container](https://github.com/anthropics/claude-code/tree/main/.devcontainer)
as closely as possible. It exists as a clean upstream baseline to diff against, not as the
template to start projects from.

**For real use, start from the [`generic`](../../tree/generic) branch** — same idea, but
on plain `ubuntu:24.04` with a hardened firewall, no general `sudo`, and Claude Code
installed from Anthropic's signed apt repo.

## What's here

`node:20` running as the non-root `node` user, zsh + vim, Claude Code installed globally
via npm, and `git`, `git-delta`, `gh`, `jq`, `fzf` plus the firewall's networking tools.
VS Code gets the Claude Code, ESLint, Prettier, and GitLens extensions.

```
.devcontainer/
  devcontainer.json   Build args, mounts, extensions, settings
  Dockerfile          node:20 + tools + Claude Code
  init-firewall.sh    Default-deny egress allowlist
```

## Getting started

Install [Docker](https://www.docker.com/) and VS Code's
[Dev Containers extension](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-containers),
open this folder, and click **Reopen in Container**. The firewall script runs on every
start before you get a terminal. Then run `claude` and sign in — auth persists in a
per-project Docker volume, so a rebuild won't log you out.

## Firewall

`init-firewall.sh` sets the default policy to `DROP` and allows GitHub's published CIDR
ranges, `registry.npmjs.org`, Anthropic's API and sign-in hosts, Claude Code's telemetry
endpoints, the VS Code marketplace, DNS, localhost, outbound SSH, and the host's `/24`.
Everything else is rejected immediately. It then verifies itself: `example.com` must fail
and `api.github.com` must succeed.

Add hosts to the domain list in the script and restart to extend it. Note that it resolves
names once at start, so an allowlisted service that rotates IPs goes dark until you re-run
`sudo /usr/local/bin/init-firewall.sh`; the `generic` branch documents these limits in
full, and they apply here too.

## Local changes vs upstream

Kept intentionally minimal, so the diff stays readable:

- Added `claude.ai`, `claude.com`, `platform.claude.com`, and `downloads.claude.ai` to the
  allowlist — upstream's list predates the current sign-in flow, so a fresh container
  couldn't complete browser auth.
- Removed the `ZSH_IN_DOCKER_VERSION` build arg and `POWERLEVEL9K_DISABLE_GITSTATUS`, both
  left dead when upstream dropped powerlevel10k.
- Added an empty `.zshrc`, since `SHELL=/bin/zsh` with no config makes every new terminal
  open zsh's first-run wizard.
