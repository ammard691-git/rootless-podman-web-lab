#!/usr/bin/env bash
# Check every layer of the lab and print PASS or FAIL for each.
# Run as the same normal user:  bash scripts/02-verify.sh
set -uo pipefail

SERVICE="podman-lab-web.service"
CONTAINER="podman-lab-web"
CONTENT_DIR="$HOME/podman-lab/content"
URL="http://localhost:8080"
fails=0

check() {
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then
    printf 'PASS  %s\n' "$name"
  else
    printf 'FAIL  %s\n' "$name"
    fails=$((fails + 1))
  fi
}

# shellcheck disable=SC2016  # single quotes are intended: bash -c expands them
check "podman runs rootless" \
  bash -c '[ "$(podman info --format "{{.Host.Security.Rootless}}")" = "true" ]'
check "image exists in this user's storage" podman image exists localhost/podman-lab-web:1.0
check "service is active" systemctl --user is-active --quiet "$SERVICE"
check "container is running" \
  bash -c "podman ps --filter name=^${CONTAINER}\$ --format '{{.Names}}' | grep -qx ${CONTAINER}"
check "page answers on port 8080" bash -c "curl -fsS $URL/ | grep -q 'rootless podman'"
check "volume file is served from the host" bash -c "curl -fsS $URL/shared/notes.txt | grep -q 'volume works'"
check "linger is on (service survives reboot)" \
  bash -c "loginctl show-user $USER --property=Linger | grep -qx Linger=yes"

# SELinux label check only makes sense where SELinux is on (RHEL, Fedora).
if command -v getenforce >/dev/null && [ "$(getenforce)" != "Disabled" ]; then
  # shellcheck disable=SC2016
  check "SELinux is Enforcing" bash -c '[ "$(getenforce)" = "Enforcing" ]'
  check "volume dir is labelled container_file_t" \
    bash -c "ls -Zd $CONTENT_DIR | grep -q container_file_t"
else
  echo "SKIP  SELinux checks (SELinux not available on this host)"
fi

echo
if [ "$fails" -eq 0 ]; then
  echo "All checks passed. Next proof: reboot, log in again, run this script once more."
else
  echo "$fails check(s) failed. See 'Common traps' in the README."
  exit 1
fi
