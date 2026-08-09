# .claude/

Project-level Claude Code configuration goes here — things like:

- `settings.json` — project settings (permissions, hooks, model overrides) that apply
  to anyone working in this repo, checked into version control.
- `settings.local.json` — personal overrides, gitignored, for your own machine only.
- `commands/` — custom slash commands scoped to this project.
- `CLAUDE.md` (usually kept at the repo root, not in here) — persistent project
  instructions Claude reads automatically at the start of every session.

Note: this is separate from the *container-wide* Claude config that lives at
`/home/vscode/.claude` inside the dev container (see `.devcontainer/devcontainer.json`),
which holds your login/auth and persists across rebuilds via a named Docker volume.
This folder is project-scoped and travels with the repo itself.

Empty for now — add `settings.json` or slash commands here as the project needs them.
