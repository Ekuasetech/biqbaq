# The video worker (PRD §11.5, Q-85). Build from the repository root:
#   docker build -f workers/video/Dockerfile -t biqbaq-video-worker .
# Free tools only: FFmpeg, Piper (MIT release 2023.11.14-2), the public-domain LJ Speech voice,
# and the Patrick Hand font (SIL Open Font Licence).
FROM node:22-slim

ARG TARGETARCH
RUN apt-get update && apt-get install -y --no-install-recommends ffmpeg ca-certificates curl \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /opt/video
RUN case "$TARGETARCH" in arm64) PIPER_ARCH=aarch64 ;; *) PIPER_ARCH=x86_64 ;; esac \
  && curl -fsSL "https://github.com/rhasspy/piper/releases/download/2023.11.14-2/piper_linux_${PIPER_ARCH}.tar.gz" | tar -xz -C /opt/video \
  && mkdir -p voices fonts music \
  && curl -fsSL -o voices/en_US-ljspeech-medium.onnx "https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/ljspeech/medium/en_US-ljspeech-medium.onnx" \
  && curl -fsSL -o voices/en_US-ljspeech-medium.onnx.json "https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/ljspeech/medium/en_US-ljspeech-medium.onnx.json" \
  && curl -fsSL -o fonts/PatrickHand-Regular.ttf "https://github.com/google/fonts/raw/main/ofl/patrickhand/PatrickHand-Regular.ttf" \
  && curl -fsSL -o fonts/OFL.txt "https://github.com/google/fonts/raw/main/ofl/patrickhand/OFL.txt"

COPY apps/web/public/icons/icon-192.png /opt/video/logo.png
COPY workers/video/assets/hand.svg /opt/video/hand.svg
# Lucide icons (ISC licence), drawn by the hand for each point.
RUN cd /tmp && npm pack lucide-static@1.86.0 >/dev/null 2>&1 && tar -xzf lucide-static-1.86.0.tgz && mkdir -p /opt/video/icons && cp package/icons/*.svg package/LICENSE /opt/video/icons/ && rm -rf /tmp/package /tmp/lucide-static-1.86.0.tgz
# Royalty-free tracks chosen by the owner, if any (Q-85), with "<name>.credit.txt" credits.
COPY workers/video/music/ /opt/video/music/

WORKDIR /app
COPY workers/video/package.json workers/video/
RUN cd workers/video && npm install --omit=dev --no-audit --no-fund
COPY workers/video/src workers/video/src
COPY apps/web/src/modules/blog-video apps/web/src/modules/blog-video

WORKDIR /app/workers/video
CMD ["npm", "start"]
