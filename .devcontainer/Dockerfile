FROM ubuntu:24.04

ARG TZ=Etc/UTC
ENV TZ="$TZ"

ARG USERNAME=dev
ARG USER_UID=1000
ARG USER_GID=1000

# Minimal package set:
#   ca-certificates, curl, gnupg  - fetching/verifying the Claude Code apt repo,
#                                   and the curl checks in init-firewall.sh
#   iptables, ipset, iproute2,
#   dnsutils, aggregate, jq       - required by init-firewall.sh
#   git, sudo, less, procps       - everyday basics
#   vim-tiny                      - provides /usr/bin/vi, so EDITOR below and
#                                   `git commit` without -m actually work
# Everything else is deliberately absent; add project tools in the marked block
# at the bottom of this file.
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates \
      curl \
      gnupg \
      sudo \
      less \
      procps \
      vim-tiny \
      git \
      iptables \
      ipset \
      iproute2 \
      dnsutils \
      aggregate \
      jq \
    && rm -rf /var/lib/apt/lists/*

# Install Claude Code from Anthropic's signed apt repository. This installs the
# same native binary as the standalone installer -- it does not need Node.js at
# install time or at runtime. The fingerprint check makes the build fail loudly
# if the key served is not Anthropic's release signing key.
ARG CLAUDE_CODE_SIGNING_KEY_FPR=31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE
ARG CLAUDE_CODE_CHANNEL=stable
RUN install -d -m 0755 /etc/apt/keyrings \
    && curl -fsSL https://downloads.claude.ai/keys/claude-code.asc \
         -o /etc/apt/keyrings/claude-code.asc \
    && gpg --show-keys --with-colons /etc/apt/keyrings/claude-code.asc \
         | awk -F: '$1 == "fpr" { print $10 }' \
         | grep -qx "${CLAUDE_CODE_SIGNING_KEY_FPR}" \
    && echo "deb [signed-by=/etc/apt/keyrings/claude-code.asc] https://downloads.claude.ai/claude-code/apt/${CLAUDE_CODE_CHANNEL} ${CLAUDE_CODE_CHANNEL} main" \
         > /etc/apt/sources.list.d/claude-code.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends claude-code \
    && rm -rf /var/lib/apt/lists/*

# ubuntu:24.04 ships a default `ubuntu` user at UID 1000; remove it so the
# devcontainer user can own that UID and match the host user's file ownership.
RUN userdel -r ubuntu 2>/dev/null || true

RUN groupadd --gid ${USER_GID} ${USERNAME} \
    && useradd --uid ${USER_UID} --gid ${USER_GID} --create-home --shell /bin/bash ${USERNAME} \
    && mkdir -p /workspace /home/${USERNAME}/.claude /commandhistory \
    && touch /commandhistory/.bash_history \
    && chown -R ${USERNAME}:${USERNAME} /workspace /home/${USERNAME} /commandhistory

# Persist shell history to the /commandhistory volume across container rebuilds.
# HISTFILE is what actually redirects history to the volume; PROMPT_COMMAND just
# flushes it after every command instead of only at shell exit.
RUN printf '%s\n' \
      "export PROMPT_COMMAND='history -a'" \
      "export HISTFILE=/commandhistory/.bash_history" \
      >> /home/${USERNAME}/.bashrc

# The firewall is the only thing ${USERNAME} may run as root, and it must stay
# root-owned and non-writable by ${USERNAME} -- otherwise the NOPASSWD rule below
# becomes a way to run arbitrary code as root and switch the firewall off.
COPY init-firewall.sh /usr/local/bin/init-firewall.sh
RUN chown root:root /usr/local/bin/init-firewall.sh \
    && chmod 0755 /usr/local/bin/init-firewall.sh \
    && echo "${USERNAME} ALL=(root) NOPASSWD: /usr/local/bin/init-firewall.sh" \
      > /etc/sudoers.d/init-firewall \
    && chmod 0440 /etc/sudoers.d/init-firewall

# Helps tools (and Claude) tell they are running inside the container.
ENV DEVCONTAINER=true
ENV EDITOR=vi
ENV VISUAL=vi

WORKDIR /workspace
USER ${USERNAME}

# --- Add your project toolchain below -------------------------------------
# e.g. a language runtime, linters, or CLIs this project needs. Note that the
# firewall does NOT apply during `docker build` (it runs at container start via
# postStartCommand), so builds have unrestricted network access.
#
# USER root
# RUN apt-get update && apt-get install -y --no-install-recommends \
#       python3 python3-venv python3-pip \
#     && rm -rf /var/lib/apt/lists/*
# USER ${USERNAME}
# --------------------------------------------------------------------------
