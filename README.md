# Rootless Podman web service on RHEL 9

A small, complete lab: build a container image, run it **without root**, give it a **persistent volume** that works with **SELinux enforcing**, and hand it to **systemd** so it comes back after a reboot.

It is the same chain of skills the RHCSA container objective tests, done the way a production RHEL host would run it.

```
 you (normal user, real login)          RHEL 9 host, SELinux Enforcing
 ─────────────────────────────          ─────────────────────────────────────────────
 podman build  ──► image                ~/podman-lab/content  (label: container_file_t)
                     │                          │  mounted read-only at /var/www/html/shared
 Quadlet file  ──► systemd --user ──► container podman-lab-web (UID 1001 inside)
                     ▲                          │  host :8080 ──► container :8080
 loginctl enable-linger                         ▼
 (user's systemd starts at boot)        curl http://localhost:8080
```

## Mental model: four layers

Each layer depends on the one above it. Every common failure breaks exactly one layer.

1. **Who:** a normal user with a real login session. Rootless podman keeps images and containers in *that user's* storage, not root's.
2. **What:** an image. A frozen template built from `app/Containerfile`.
3. **Run:** a container. A running copy of the image, with a port (`host:container`) and a volume (`host:container:options`).
4. **Survive reboot:** systemd. A Quadlet file describes the container; systemd runs it as a user service; linger starts that user's systemd at boot.

## What is in this repo

| Path | What it does |
|---|---|
| `app/Containerfile` | Builds the web image from Red Hat's free UBI 9 Apache image (non-root, port 8080) |
| `app/index.html` | The page baked into the image |
| `quadlet/podman-lab-web.container` | Quadlet unit: podman turns it into `podman-lab-web.service` |
| `scripts/01-setup.sh` | Builds, creates the volume, installs the unit, starts it, turns on linger |
| `scripts/02-verify.sh` | Checks every layer and prints PASS or FAIL |
| `scripts/99-cleanup.sh` | Removes everything so you can redo the lab from memory |
| `.github/workflows/ci.yml` | On every push: lints the scripts, validates the Quadlet unit, builds and runs the image |

## Run it

On a RHEL 9 VM (9.2 or newer, for Quadlet).

As root, once:

```bash
dnf install -y container-tools git
```

As your normal user, logged in with ssh (not `su -`):

```bash
ssh student@localhost
git clone https://github.com/ammard691-git/rootless-podman-web-lab.git
cd rootless-podman-web-lab
bash scripts/01-setup.sh
bash scripts/02-verify.sh
```

Then prove the reboot layer:

```bash
sudo reboot
# log back in with ssh, then:
bash scripts/02-verify.sh
```

## Step by step, and why

### 1. Log in as a normal user with ssh

```bash
ssh student@localhost
echo $XDG_RUNTIME_DIR      # should print /run/user/<uid>
```

**Why:** rootless podman and `systemctl --user` need the user's runtime directory. `ssh` creates a real login session; `su - student` often leaves `XDG_RUNTIME_DIR` empty, and you get "Failed to connect to bus".

### 2. Build the image

```bash
podman build -t localhost/podman-lab-web:1.0 app
podman images
```

**Why:** the image is built into this user's storage. If you build as root, the user's service will not find it. The base image `registry.access.redhat.com/ubi9/httpd-24` is free and needs no login. It runs as UID 1001 and listens on 8080, so it never needs root.

### 3. Create the host directory for the volume

```bash
mkdir -p ~/podman-lab/content
echo "hello from the host" > ~/podman-lab/content/notes.txt
```

**Why:** data that must outlive the container lives on the host. The user creates the directory, so the user owns it. No `chown` to someone else, never `chmod 777`.

### 4. Install the Quadlet unit

```bash
mkdir -p ~/.config/containers/systemd
cp quadlet/podman-lab-web.container ~/.config/containers/systemd/
systemctl --user daemon-reload
```

The important lines in the unit:

```ini
Image=localhost/podman-lab-web:1.0
PublishPort=8080:8080
Volume=%h/podman-lab/content:/var/www/html/shared:ro,Z
```

**Why each part:**

- `PublishPort=8080:8080`: host port to container port. A rootless user cannot bind ports below 1024, so 8080, not 80.
- `%h`: systemd's name for the user's home directory.
- `ro`: the container may only read the volume. The web server has no reason to write there, so it cannot.
- `Z`: podman relabels the directory `container_file_t` so SELinux lets the container read it. SELinux stays Enforcing.
- `daemon-reload`: this is the moment podman's generator turns the `.container` file into `podman-lab-web.service`.

### 5. Start the service

```bash
systemctl --user start podman-lab-web.service
systemctl --user status podman-lab-web.service
podman ps
curl http://localhost:8080/
curl http://localhost:8080/shared/notes.txt
```

**Why `start` and not `enable`:** a Quadlet service is generated, so `systemctl --user enable` fails. The `[Install] WantedBy=default.target` line in the `.container` file is what starts it at boot.

### 6. Turn on linger

```bash
loginctl enable-linger student       # as root, or as the user if policy allows
loginctl show-user student --property=Linger    # Linger=yes
```

**Why:** without linger, the user's systemd only runs while the user is logged in. The service works now and is gone after a reboot, which is exactly when a grader or an on-call engineer checks.

### 7. Optional: reach it from another machine

```bash
sudo firewall-cmd --permanent --add-port=8080/tcp
sudo firewall-cmd --reload
```

## The RHCSA way: `podman generate systemd`

The exam and many older guides use `podman generate systemd` instead of Quadlet. Same result, older method. On newer podman it prints a deprecation warning, but the file is still written.

```bash
podman run -d --name podman-lab-web -p 8080:8080 \
  -v ~/podman-lab/content:/var/www/html/shared:ro,Z \
  localhost/podman-lab-web:1.0
mkdir -p ~/.config/systemd/user && cd ~/.config/systemd/user
podman generate systemd --name podman-lab-web --files --new
podman stop podman-lab-web && podman rm podman-lab-web
systemctl --user daemon-reload
systemctl --user enable --now container-podman-lab-web.service
```

Here `enable` works, because this is a normal unit file you own.

**Quadlet or generate systemd?** Quadlet is a short, declarative file you can keep in Git and review; podman regenerates the unit on every `daemon-reload`, so upgrades pick up fixes. `generate systemd` writes a long unit once, frozen at that podman version. For a new system, use Quadlet. For the exam, use what the task asks.

## Common traps

| What you see | Cause | Fix |
|---|---|---|
| `Failed to connect to bus` on `systemctl --user` | Logged in with `su -` | `exit`, then `ssh student@localhost` |
| Service cannot find the image | Image built as root | Build again as the user |
| `Permission denied` reading the volume | Missing `Z`, or wrong owner | Add `Z`; the user should own the directory |
| Service gone after reboot | No linger | `loginctl enable-linger student` |
| `systemctl --user enable` fails for the Quadlet service | Generated units cannot be enabled | Use `start`; `[Install]` handles boot |
| `daemon-reload` makes no service | File in the wrong folder or wrong extension | `~/.config/containers/systemd/<name>.container` |
| `bind: permission denied` on port 80 | Rootless users cannot use ports below 1024 | Publish 8080 |
| `name already in use` | An old hand-made container exists | `podman rm -f podman-lab-web` |

Two things are never the fix: `setenforce 0` and `chmod 777`.

## Design trade-offs

- **Security:** no root anywhere at runtime. The container runs as UID 1001 inside a user namespace, the volume is read-only, and SELinux confines it. The cost: no ports below 1024 and a little more setup (linger, user units).
- **Reliability:** `Restart=on-failure` restarts the container if it crashes, and linger brings it back after a reboot. It is still one container on one host; a real service would add a second host and a load balancer.
- **Operability:** logs go to the journal (`journalctl --user -u podman-lab-web`), the unit lives in Git, and `02-verify.sh` gives a repeatable health check.
- **Cost:** runs on any RHEL 9 VM, including a free Red Hat Developer subscription. No orchestrator to pay for or run.

## What this lab shows

- Building an OCI image from a Containerfile on a UBI base
- Running containers rootless and knowing why it matters
- Persistent storage with correct SELinux labels instead of disabling SELinux
- Managing a container as a systemd user service with Quadlet, and with `podman generate systemd`
- Making a user service survive reboot with linger
- Verifying each layer with a script, and checking the build in CI

## How this was tested

- The GitHub Actions workflow builds the real image, runs it rootless with the port and volume, and checks both pages on every push. See the Actions tab.
- The Quadlet file was checked with podman's own generator (`quadlet -dryrun`).
- The full systemd user service, linger and the SELinux label check need a real RHEL 9 VM. Run `01-setup.sh`, `02-verify.sh`, reboot, and `02-verify.sh` again on your own VM: that is the real proof.

## Next steps

- Add a `HealthCmd=` line to the Quadlet file so podman can mark the container unhealthy.
- Push the image to a registry (Quay or GHCR) and pull it on a second VM.
- Run the same image on Kubernetes with `podman kube generate`, and compare the YAML with the Quadlet file.
