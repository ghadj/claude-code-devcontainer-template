#!/usr/bin/env bash
# Default-deny outbound firewall: only the domains below are reachable from
# the container. Re-run automatically on every container start via
# postStartCommand in devcontainer.json, since iptables rules don't persist.
set -euo pipefail
IFS=$'\n\t'

# Add/remove domains here as your project needs. Keep it to what Claude Code
# and your toolchain actually require — that's the whole point of the allowlist.
ALLOWED_DOMAINS=(
  # Claude Code / Anthropic API
  "api.anthropic.com"
  "console.anthropic.com"
  "statsig.anthropic.com"
  "sentry.io"
  # Source control
  "github.com"
  "api.github.com"
  "raw.githubusercontent.com"
  "objects.githubusercontent.com"
  # Package registries — trim to what you actually use
  "registry.npmjs.org"
  "pypi.org"
  "files.pythonhosted.org"
)

echo "[init-firewall] Resetting rules..."
iptables -F
iptables -X
ipset destroy allowed-domains 2>/dev/null || true
ipset create allowed-domains hash:ip

echo "[init-firewall] Resolving allowlisted domains..."
for domain in "${ALLOWED_DOMAINS[@]}"; do
  ips=$(dig +short "$domain" A | grep -E '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' || true)
  if [ -z "$ips" ]; then
    echo "[init-firewall] WARNING: could not resolve $domain"
    continue
  fi
  for ip in $ips; do
    ipset add allowed-domains "$ip" 2>/dev/null || true
  done
done

# Loopback and already-established connections
iptables -A INPUT -i lo -j ACCEPT
iptables -A OUTPUT -o lo -j ACCEPT
iptables -A INPUT -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -A OUTPUT -m state --state ESTABLISHED,RELATED -j ACCEPT

# DNS resolution
iptables -A OUTPUT -p udp --dport 53 -j ACCEPT
iptables -A OUTPUT -p tcp --dport 53 -j ACCEPT

# Allowlisted domains over HTTP/HTTPS
iptables -A OUTPUT -p tcp -m set --match-set allowed-domains dst --dport 443 -j ACCEPT
iptables -A OUTPUT -p tcp -m set --match-set allowed-domains dst --dport 80 -j ACCEPT

# Default deny everything else
iptables -P INPUT DROP
iptables -P FORWARD DROP
iptables -P OUTPUT DROP

echo "[init-firewall] Verifying default-deny policy..."
if curl -s --max-time 3 https://example.com >/dev/null 2>&1; then
  echo "[init-firewall] FAILED: reached a non-allowlisted domain — rules not effective."
  exit 1
fi
echo "[init-firewall] OK: non-allowlisted domains are blocked."

if curl -s --max-time 5 https://api.anthropic.com >/dev/null 2>&1; then
  echo "[init-firewall] OK: api.anthropic.com is reachable."
else
  echo "[init-firewall] WARNING: could not reach api.anthropic.com — check DNS/allowlist."
fi
