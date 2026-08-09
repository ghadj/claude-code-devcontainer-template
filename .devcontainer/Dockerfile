FROM mcr.microsoft.com/devcontainers/base:ubuntu-24.04

ARG USERNAME=vscode

# Tools needed by init-firewall.sh (iptables/ipset for rules, dig for DNS
# resolution of allowlisted domains) plus a couple of everyday CLI basics.
RUN apt-get update && apt-get install -y --no-install-recommends \
        iptables \
        ipset \
        dnsutils \
        iproute2 \
        curl \
        git \
        ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# --- Add your own project toolchain below, e.g.: ---
# RUN apt-get update && apt-get install -y --no-install-recommends python3 python3-pip \
#     && rm -rf /var/lib/apt/lists/*

COPY init-firewall.sh /usr/local/bin/init-firewall.sh
RUN chmod +x /usr/local/bin/init-firewall.sh \
    && echo "${USERNAME} ALL=(root) NOPASSWD: /usr/local/bin/init-firewall.sh" > /etc/sudoers.d/init-firewall \
    && chmod 0440 /etc/sudoers.d/init-firewall

USER ${USERNAME}
