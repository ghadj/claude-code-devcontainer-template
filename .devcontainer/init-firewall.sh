#!/usr/bin/env bash
# Default-deny outbound firewall for the dev container.
#
# Only the destinations built below are reachable; everything else is rejected.
# iptables rules do not survive a container restart, so this runs on every start
# via postStartCommand in devcontainer.json.
#
# To allow another destination, add it to ALLOWED_DOMAINS and restart the
# container (or re-run `sudo /usr/local/bin/init-firewall.sh`).
set -euo pipefail
IFS=$'\n\t'

# Domains resolved to A records and added to the allowed-domains ipset.
ALLOWED_DOMAINS=(
  # --- Claude Code: required ---
  "api.anthropic.com"       # API requests, WebFetch safety check, feature flags
  "claude.ai"               # claude.ai account authentication
  "claude.com"              # sign-in redirect target
  "platform.claude.com"     # OAuth token exchange/refresh (both account types)
  "downloads.claude.ai"     # updates and plugin downloads
  "code.claude.com"         # documentation lookups

  # --- Claude Code: optional operational telemetry ---
  # Not required. Uncomment only if you want error/telemetry reporting to work;
  # CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 turns both off instead.
  # "http-intake.logs.us5.datadoghq.com"
  # "browser-intake-us5-datadoghq.com"

  # --- VS Code ---
  # Needed for the extension declared in devcontainer.json: this script runs at
  # container start, before VS Code installs extensions into the container.
  "marketplace.visualstudio.com"
  "vscode.blob.core.windows.net"
  "update.code.visualstudio.com"

  # --- Package registries: uncomment what this project actually needs ---
  # Left off by default so each project opts in to its own supply chain.
  # "registry.npmjs.org"
  # "pypi.org"
  # "files.pythonhosted.org"
  # "proxy.golang.org"
  # "crates.io"
  # "static.crates.io"

  # Plugin metadata and install counts shown by /plugin, plus artifact uploads.
  # Allowing this allows *every* Google Cloud Storage bucket, so it is opt-in.
  # "storage.googleapis.com"
)

# GitHub publishes its egress ranges as CIDRs. Using those instead of a one-shot
# `dig github.com` matters because git, the API and raw content resolve to many
# rotating addresses. Set to false to drop GitHub access entirely.
ALLOW_GITHUB=true

log() { echo "[init-firewall] $*"; }

# --- 1. Preserve Docker's embedded DNS -------------------------------------
# Docker's resolver lives at 127.0.0.11 and is wired up with nat rules that the
# flush below would destroy, taking all name resolution with it.
DOCKER_DNS_RULES=$(iptables-save -t nat | grep '127\.0\.0\.11' || true)

iptables -F
iptables -X
iptables -t nat -F
iptables -t nat -X
iptables -t mangle -F
iptables -t mangle -X
ipset destroy allowed-domains 2>/dev/null || true

if [ -n "$DOCKER_DNS_RULES" ]; then
  log "Restoring Docker DNS rules..."
  iptables -t nat -N DOCKER_OUTPUT 2>/dev/null || true
  iptables -t nat -N DOCKER_POSTROUTING 2>/dev/null || true
  echo "$DOCKER_DNS_RULES" | xargs -L 1 iptables -t nat
else
  log "No Docker DNS rules to restore"
fi

# --- 2. Build the allowed destination set ----------------------------------
# hash:net holds both single addresses and CIDR ranges.
ipset create allowed-domains hash:net -exist

if [ "$ALLOW_GITHUB" = true ]; then
  log "Fetching GitHub IP ranges..."
  gh_ranges=$(curl -sS --connect-timeout 10 https://api.github.com/meta)
  if ! echo "$gh_ranges" | jq -e '.web and .api and .git' >/dev/null 2>&1; then
    log "ERROR: could not fetch usable GitHub ranges from api.github.com/meta"
    exit 1
  fi
  while read -r cidr; do
    if [[ ! "$cidr" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}/[0-9]{1,2}$ ]]; then
      log "ERROR: invalid CIDR from GitHub meta: $cidr"
      exit 1
    fi
    ipset add allowed-domains "$cidr" -exist
  done < <(echo "$gh_ranges" | jq -r '(.web + .api + .git)[]' | grep -v ':' | aggregate -q)
  log "Added GitHub ranges"
fi

# A domain that fails to resolve warns rather than aborting: one stale or
# mistyped entry shouldn't stop the container from starting, and the
# verification step at the end still catches a genuinely broken allowlist.
resolved_any=false
for domain in "${ALLOWED_DOMAINS[@]}"; do
  ips=$(dig +noall +answer A "$domain" | awk '$4 == "A" { print $5 }' | sort -u)
  if [ -z "$ips" ]; then
    log "WARNING: could not resolve $domain -- skipping"
    continue
  fi
  while read -r ip; do
    if [[ ! "$ip" =~ ^[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}$ ]]; then
      log "WARNING: ignoring non-IPv4 answer for $domain: $ip"
      continue
    fi
    ipset add allowed-domains "$ip" -exist
    resolved_any=true
  done < <(echo "$ips")
  log "Resolved $domain"
done

if [ "$resolved_any" = false ] && [ "$ALLOW_GITHUB" != true ]; then
  log "ERROR: nothing resolved -- refusing to apply an empty allowlist"
  exit 1
fi

# --- 3. IPv4 rules ----------------------------------------------------------
iptables -A INPUT -i lo -j ACCEPT
iptables -A OUTPUT -o lo -j ACCEPT

# DNS. Without this nothing resolves, including the allowlisted hosts.
iptables -A OUTPUT -p udp --dport 53 -j ACCEPT
iptables -A OUTPUT -p tcp --dport 53 -j ACCEPT

# Inbound from the host network, so published ports and the host's own tooling
# can reach into the container. Deliberately one-directional: the container is
# NOT allowed to open connections out to the host subnet, which on a default
# bridge network would mean every other container on the host.
HOST_IP=$(ip route | grep '^default' | cut -d' ' -f3)
if [ -z "$HOST_IP" ]; then
  log "ERROR: failed to detect host IP from default route"
  exit 1
fi
HOST_NETWORK=$(echo "$HOST_IP" | sed 's/\.[0-9]*$/.0\/24/')
log "Host network: $HOST_NETWORK (inbound only)"
iptables -A INPUT -s "$HOST_NETWORK" -j ACCEPT

iptables -P INPUT DROP
iptables -P FORWARD DROP
iptables -P OUTPUT DROP

# Replies on connections already permitted by the rules above.
iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT

# Allowlisted destinations, restricted to the ports we actually need. SSH is
# scoped to the same set so git-over-SSH to GitHub works without opening port 22
# to the rest of the internet.
iptables -A OUTPUT -p tcp -m set --match-set allowed-domains dst --dport 443 -j ACCEPT
iptables -A OUTPUT -p tcp -m set --match-set allowed-domains dst --dport 80 -j ACCEPT
iptables -A OUTPUT -p tcp -m set --match-set allowed-domains dst --dport 22 -j ACCEPT

# REJECT rather than DROP so blocked calls fail immediately instead of hanging.
iptables -A OUTPUT -j REJECT --reject-with icmp-admin-prohibited

# --- 4. IPv6: deny everything ----------------------------------------------
# The allowlist above is IPv4-only, so any working IPv6 path would route around
# it entirely. Loopback stays up because some tooling binds to ::1.
if command -v ip6tables >/dev/null 2>&1; then
  if ip6tables -L >/dev/null 2>&1; then
    ip6tables -F || true
    ip6tables -X || true
    ip6tables -A INPUT -i lo -j ACCEPT
    ip6tables -A OUTPUT -o lo -j ACCEPT
    ip6tables -P INPUT DROP
    ip6tables -P FORWARD DROP
    ip6tables -P OUTPUT DROP
    log "IPv6 set to default-deny"
  else
    log "IPv6 unavailable in this kernel; skipping"
  fi
fi

# --- 5. Verify --------------------------------------------------------------
log "Verifying..."

if curl -s --connect-timeout 5 https://example.com >/dev/null 2>&1; then
  log "FAILED: reached example.com, which is not allowlisted"
  exit 1
fi
log "OK: non-allowlisted destinations are blocked"

if ! curl -s --connect-timeout 5 -o /dev/null https://api.anthropic.com; then
  log "FAILED: cannot reach api.anthropic.com"
  exit 1
fi
log "OK: api.anthropic.com is reachable"

log "Firewall active"
