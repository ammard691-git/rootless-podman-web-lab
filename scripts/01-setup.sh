#!/usr/bin/env bash
# Build the image, create the volume, install the Quadlet unit and start the service.
# Run as your normal user (not root), from the repo root:  bash scripts/01-setup.sh
set -euo pipefail

IMAGE="localhost/podman-lab-web:1.0"
CONTENT_DIR="$HOME/podman-lab/content"
QUADLET_DIR="$HOME/.config/containers/systemd"
SERVICE="podman-lab-web.service"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

step() { printf '\n==> %s\n' "$*"; }

step "1. Check we are a normal user with a real login session"
if [ "$(id -u)" -eq 0 ]; then
  echo "Do not run this as root. Rootless podman stores images per user."
  exit 1
fi
if [ -z "${XDG_RUNTIME_DIR:-}" ]; then
  echo "XDG_RUNTIME_DIR is empty. Log in with: ssh $USER@localhost (not su -)."
  exit 1
fi
command -v podman >/dev/null || { echo "podman missing. As root: dnf install -y container-tools"; exit 1; }

step "2. Build the image as this user"
podman build -t "$IMAGE" "$REPO_ROOT/app"

step "3. Create the host directory for the volume (owned by $USER)"
mkdir -p "$CONTENT_DIR"
echo "Written on the host at $(date -Is). If you can read this through port 8080, the volume works." \
  > "$CONTENT_DIR/notes.txt"

step "4. Install the Quadlet unit"
mkdir -p "$QUADLET_DIR"
cp "$REPO_ROOT/quadlet/podman-lab-web.container" "$QUADLET_DIR/"

step "5. Let systemd generate and start the service"
systemctl --user daemon-reload
systemctl --user restart "$SERVICE"
systemctl --user --no-pager status "$SERVICE" | head -n 5

step "6. Turn on linger so the service starts at boot"
if loginctl enable-linger "$USER" 2>/dev/null; then
  echo "Linger is on for $USER."
else
  echo "Could not enable linger as $USER. As root run: loginctl enable-linger $USER"
fi

step "Done. Now run bash scripts/02-verify.sh"
