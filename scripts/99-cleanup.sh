#!/usr/bin/env bash
# Remove everything the lab created, so you can redo it from memory.
set -uo pipefail

systemctl --user stop podman-lab-web.service 2>/dev/null
rm -f "$HOME/.config/containers/systemd/podman-lab-web.container"
systemctl --user daemon-reload
podman rm -f podman-lab-web 2>/dev/null
podman rmi -f localhost/podman-lab-web:1.0 2>/dev/null
rm -rf "$HOME/podman-lab"
echo "Cleaned up. Linger is left as it is; to turn it off: loginctl disable-linger $USER"
