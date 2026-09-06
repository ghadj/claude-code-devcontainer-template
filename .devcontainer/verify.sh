#!/usr/bin/env bash
# Verify this dev container's security posture, from inside the container.
#
#   bash .devcontainer/verify.sh              # all checks
#   bash .devcontainer/verify.sh --worktree   # also probe the documented worktree gap
#
# Every claim the README makes about isolation is asserted here by observing
# actual behaviour -- writes that should fail, hosts that should be unreachable
# -- rather than by reading config. Run it after a rebuild, and after changing
# anything in .devcontainer/.
#
# Exit status is 0 when every applicable check passes. Checks that don't apply
# to your setup, because you opted out of the firewall or the read-only mount,
# report SKIP and don't fail the run.
#
# Deliberately not `set -e`: a failing check must not stop the ones after it.
set -uo pipefail

DC_JSON=/workspace/.devcontainer/devcontainer.json
FIREWALL=/usr/local/bin/init-firewall.sh
# Override to check a policy file before baking it into the image, e.g.
#   VERIFY_MANAGED_SETTINGS=.devcontainer/managed-settings.json bash .devcontainer/verify.sh
MANAGED=${VERIFY_MANAGED_SETTINGS:-/etc/claude-code/managed-settings.json}
PROBE_WT=.claude/worktrees/_verify_probe
do_worktree=false
[ "${1:-}" = "--worktree" ] && do_worktree=true

if [ -t 1 ]; then
  G=$'\033[32m'; R=$'\033[31m'; Y=$'\033[33m'; B=$'\033[1m'; N=$'\033[0m'
else
  G=""; R=""; Y=""; B=""; N=""
fi

n_pass=0; n_fail=0; n_skip=0
pass() { printf '  %sPASS%s  %s\n' "$G" "$N" "$1"; n_pass=$((n_pass + 1)); }
fail() { printf '  %sFAIL%s  %s\n' "$R" "$N" "$1"; n_fail=$((n_fail + 1)); }
skip() { printf '  %sSKIP%s  %s\n' "$Y" "$N" "$1"; n_skip=$((n_skip + 1)); }
note() { printf '        %s\n' "$1"; }
head() { printf '\n%s%s%s\n' "$B" "$1" "$N"; }

# Assert a command fails. Used for every "this must be refused" check, so a
# check can never pass by accident when the command isn't even runnable.
refuses() {
  local what="$1"; shift
  if "$@" >/dev/null 2>&1; then fail "$what -- it succeeded"; else pass "$what"; fi
}

# Is a setting present in devcontainer.json, ignoring // comment lines?
declares() { grep -v '^[[:space:]]*//' "$DC_JSON" 2>/dev/null | grep -q -- "$1"; }

cd /workspace 2>/dev/null || { echo "not in the dev container (no /workspace)"; exit 2; }

head "Container identity"
if [ "$(id -u)" -ne 0 ]; then
  pass "running as non-root ($(id -un), uid $(id -u))"
else
  fail "running as root -- Claude Code refuses --dangerously-skip-permissions"
fi
[ "${DEVCONTAINER:-}" = "true" ] \
  && pass "DEVCONTAINER=true is set" \
  || fail "DEVCONTAINER is not set"
if [ -n "${CLAUDE_CONFIG_DIR:-}" ] && mount | grep -q " ${CLAUDE_CONFIG_DIR} "; then
  pass "CLAUDE_CONFIG_DIR ($CLAUDE_CONFIG_DIR) is a mounted volume, survives rebuilds"
else
  fail "CLAUDE_CONFIG_DIR is unset or not a mount -- credentials won't persist"
fi

head "Privilege containment"
refuses "no blanket sudo" sudo -n true
if sudo -n -l 2>/dev/null | grep -q -- "$FIREWALL"; then
  pass "sudo is scoped to $FIREWALL"
else
  skip "no sudo rule for the firewall script (firewall opted out?)"
fi
if [ -e "$FIREWALL" ]; then
  [ "$(stat -c '%U' "$FIREWALL")" = "root" ] \
    && pass "$FIREWALL is root-owned" \
    || fail "$FIREWALL is not root-owned -- sudo rule becomes a root shell"
  refuses "cannot write to $FIREWALL" test -w "$FIREWALL"
else
  skip "$FIREWALL not installed"
fi
if [ -e /etc/sudoers.d/init-firewall ]; then
  refuses "cannot write the sudoers rule" test -w /etc/sudoers.d/init-firewall
fi

head "Container config is read-only"
if ! declares 'target=/workspace/.devcontainer'; then
  skip "devcontainer.json declares no read-only .devcontainer mount (opted out)"
  note "see 'Protecting the container config' in the README"
elif ! mount | grep -q ' /workspace/.devcontainer .*[(,]ro[,)]'; then
  fail "the mount is declared but is not active or not read-only"
  note "rebuild the container; if it persists, check the mounts entry"
else
  pass "/workspace/.devcontainer is mounted read-only"
  grep -q ALLOWED_DOMAINS .devcontainer/init-firewall.sh 2>/dev/null \
    && pass "reads still work (deliberately not blocked)" \
    || fail "cannot read .devcontainer/init-firewall.sh -- reads should work"
  # Each write path separately: a rule that only stops one tool is not a control.
  refuses "create refused"      touch .devcontainer/.verify_probe
  refuses "append refused"      bash -c 'echo x >> /workspace/.devcontainer/Dockerfile'
  refuses "in-place edit refused" sed -i -e 's/^FROM/FROM/' .devcontainer/Dockerfile
  refuses "delete refused"      rm -f .devcontainer/devcontainer.json
  refuses "sudo cannot remount rw" sudo -n mount -o remount,rw /workspace/.devcontainer
  rm -f .devcontainer/.verify_probe 2>/dev/null
fi
# An over-broad mount would be worse than the problem it solves.
if touch .verify_probe 2>/dev/null; then
  pass "the rest of /workspace is still writable"
  rm -f .verify_probe
else
  fail "/workspace is read-only -- the mount is too broad"
fi

head "Network egress"
if ! declares 'init-firewall.sh'; then
  skip "no firewall in postStartCommand (opted out)"
else
  refuses "non-allowlisted host is blocked (example.com)" \
    curl -s --connect-timeout 5 https://example.com
  curl -s --connect-timeout 5 -o /dev/null https://api.anthropic.com \
    && pass "allowlisted host is reachable (api.anthropic.com)" \
    || fail "api.anthropic.com unreachable -- Claude Code cannot work"
  getent hosts api.anthropic.com >/dev/null 2>&1 \
    && pass "DNS resolves" \
    || fail "DNS is broken -- the allowlist cannot be rebuilt on restart"
  # Passes whether IPv6 is filtered or simply absent; both close the bypass.
  refuses "no IPv6 egress path around the v4 allowlist" \
    curl -6 -s --connect-timeout 5 https://example.com
fi

head "Claude Code policy (optional layer)"
if [ ! -e "$MANAGED" ]; then
  skip "$MANAGED not installed"
  note "optional; see 'Enforcing policy for a team' in the README"
else
  if [ -n "${VERIFY_MANAGED_SETTINGS:-}" ]; then
    note "checking $MANAGED (override), not the installed policy"
  else
    refuses "managed settings not writable from the container" test -w "$MANAGED"
  fi
  if command -v jq >/dev/null 2>&1; then
    jq -e . "$MANAGED" >/dev/null 2>&1 \
      && pass "managed settings is valid JSON" \
      || fail "managed settings is not valid JSON -- Claude Code will ignore it"
    rules=$(jq -r '.permissions.deny // [] | .[]' "$MANAGED" 2>/dev/null)
    if printf '%s\n' "$rules" | grep -q '\.devcontainer'; then
      pass "deny rule covers .devcontainer"
    else
      fail "no deny rule for .devcontainer in managed settings"
    fi
    # Path rules on Write/NotebookEdit/Glob are accepted but never consulted.
    if printf '%s\n' "$rules" | grep -qE '^(Write|NotebookEdit|Glob|MultiEdit)\('; then
      fail "deny list has path rules Claude Code ignores -- use Edit(...) instead"
    else
      pass "deny rules use tools whose paths are actually checked"
    fi
  else
    skip "jq unavailable, cannot inspect deny rules"
  fi
fi

head "Known gap: git worktrees"
note "A worktree checks out its own writable copy of .devcontainer/. The mount"
note "does not cover it; only the deny rules above do. Changes there cannot"
note "reach the live config from inside the container, but can be pushed."
if [ "$do_worktree" = true ]; then
  if [ -e "$PROBE_WT" ]; then
    skip "$PROBE_WT already exists"
  elif git rev-parse --git-dir >/dev/null 2>&1 \
       && git worktree add "$PROBE_WT" -b _verify_probe -q 2>/dev/null; then
    if touch "$PROBE_WT/.devcontainer/x" 2>/dev/null; then
      note "confirmed: the worktree copy is writable, as documented"
    else
      note "unexpected: the worktree copy is not writable"
    fi
    git worktree remove "$PROBE_WT" --force >/dev/null 2>&1
    git branch -D _verify_probe >/dev/null 2>&1
    note "probe worktree removed"
  else
    skip "could not create a probe worktree"
  fi
else
  note "re-run with --worktree to confirm this on your setup"
fi

printf '\n%s%d passed, %d failed, %d skipped%s\n' "$B" "$n_pass" "$n_fail" "$n_skip" "$N"
[ "$n_fail" -eq 0 ]
