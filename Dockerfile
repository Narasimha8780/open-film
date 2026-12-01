# syntax=docker/dockerfile:1
FROM nvidia/cuda:12.8.0-runtime-ubuntu24.04

ENV DEBIAN_FRONTEND=noninteractive
# Expose graphics (Vulkan for Chromium) and video (NVENC/NVDEC for FFmpeg) capabilities
ENV NVIDIA_VISIBLE_DEVICES=all
ENV NVIDIA_DRIVER_CAPABILITIES=all
ENV OPENFILM_NO_BROWSER=1
ENV PLAYWRIGHT_BROWSERS_PATH=/opt/playwright

# System packages: Node.js 22, FFmpeg, Vulkan loader/tools, and base utilities
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates \
    curl \
    ffmpeg \
    git \
    gnupg \
    libvulkan1 \
    mesa-vulkan-drivers \
    python3 \
    vulkan-tools \
    && mkdir -p /etc/apt/keyrings \
    && curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key | gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg \
    && echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_22.x nodistro main" > /etc/apt/sources.list.d/nodesource.list \
    && apt-get update && apt-get install -y --no-install-recommends nodejs \
    && npm install -g pnpm@9.15.9 \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /opt/openfilm

# Copy workspace manifests first for layer caching
COPY openfilm/package.json openfilm/pnpm-lock.yaml openfilm/pnpm-workspace.yaml ./
COPY openfilm/packages/openfilm/package.json ./packages/openfilm/
COPY openfilm/packages/shared/package.json ./packages/shared/

RUN pnpm install --filter openfilm... --frozen-lockfile

# Copy full openfilm source and build Studio UI
COPY openfilm/ ./
RUN pnpm --filter openfilm run build:ui \
    && ln -sf /opt/openfilm/packages/openfilm/bin/openfilm.mjs /usr/local/bin/openfilm \
    && chmod +x /opt/openfilm/packages/openfilm/bin/openfilm.mjs

# Pre-install Playwright Chromium headless shell + OS dependencies for Vulkan/WebGL rendering
RUN npx --prefix /opt/openfilm/packages/openfilm playwright-core install-deps chromium-headless-shell \
    && npx --prefix /opt/openfilm/packages/openfilm playwright-core install chromium-headless-shell

WORKDIR /workspace
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
