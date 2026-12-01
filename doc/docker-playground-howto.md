# ContinuumX Docker / Podman Playground — How To

Run the ContinuumX cloud–edge playground as containers on a Linux host (Podman Compose or Docker Compose). No VirtualBox VMs required.

For the VirtualBox appliance path, see the main [README](../README.md).

---

## What it does

The stack starts five core services (plus one optional profile):

| Service | Role |
|---|---|
| **mqtt-broker** | External MQTT broker for EdgeCore EventBus (`mqttMode: 2`) |
| **cloud** | Kubernetes control plane + ContinuumX CloudCore + Router |
| **edge** | EdgeCore, shared mapper, thermal ECU, tire-pressure ECU, NGINX |
| **servicebus-demo** | Next.js demo app on the edge (HTTP via ServiceBus) |
| **firmware-catalog** | Sole firmware source. Seeds amd64 + arm64 ECU binaries from `bin/ecu` (`…-amd64` / `…-arm64`) |
| **dtpublisher** (optional) | ContinuumX I-4 Device Twins Resources Publisher (CID 93). Compose profile only — off by default |

On first boot the containers bootstrap themselves:

1. Cloud initializes kubeadm, installs CloudCore, enables the Router (`:9443`), publishes the edge join token.
2. Edge joins CloudCore, downloads both ECU baselines from the catalog (SHA-256 checked), then starts the mapper.
3. Cloud applies the thermal and tire-pressure DeviceModels and Devices, signals the edge to re-arm the mapper, plus NGINX on the edge.
4. Hands-on checks for each function are in [docker-playground-demo.md](docker-playground-demo.md).

Cold start is usually about **1–2 minutes** after images are built.

---

## Prerequisites

- Linux host (Fedora, Debian, Ubuntu, …)
- **Podman** + `podman compose` (or Docker Compose)
- `make`
- Ability to elevate once with **sudo** or **run0** (host prep only)
- Runtime binaries in `bin/` (git submodule):

```bash
git submodule update --init --recursive
```

`make build` fails early if the amd64 mapper / ECU binaries are missing.

Do **not** run the whole stack as `sudo make run`. Use your normal user (rootless Podman). Host prep may ask for a password once.

---

## Quick start

```bash
git submodule update --init --recursive
cd docker
make build
make run
```

`make run` will:

1. Run `host-prep.sh` (kernel modules + sysctls; may check `/etc/hosts`)
2. Start the compose stack
3. Print connection info (`make info`)

Wait until status shows cloud / edge / both ECUs / mapper ready, then try the examples below.

---

## Make targets

| Target | Meaning |
|---|---|
| `make build` | Build **core** images (requires `bin/` submodule; does **not** build dtpublisher) |
| `make build cloud` | Build one core service (`mqtt-broker`, `cloud`, `edge`, `servicebus-demo`, `firmware-catalog`) |
| `make build dtpublisher` | Clone ContinuumX `dt-publisher` + build the optional I-4 image |
| `make run` | Host prep + start **core** stack + print info |
| `make run dtpublisher` | Start optional dtpublisher (compose profile; core stack stays independent) |
| `make down` | Stop containers |
| `make delete` | Remove containers (keep volumes and images) |
| `make prune` | Remove containers, **volumes**, and project images (full reset) |
| `make info` | Print SSH / URLs / MQTT / twin helpers again |
| `make revert` | Restore `/etc/hosts` from `/etc/hosts.backup` |

Volumes keep cluster and edge state across `down` / `delete`. Use `make prune` only when you want a clean cold start.

### Optional: dtpublisher (I-4)

The core playground works whether dtpublisher is present or not. It is a separate compose service behind the `dtpublisher` profile: default `make build` / `make run` never start it.

```bash
# Core stack first (or already running)
make run

# Optional publisher (needs SSH access to neotera-eu/continuumx, branch dt-publisher)
make build dtpublisher
make run dtpublisher
```

Cloud bootstrap publishes `/var/cx-join/kubeconfig` (API server `https://cloud:6443`) for this consumer. Playground mode uses `--insecure-dev` (plain HTTP on `:8443`) and `--enable-query`.

| What | URL / command |
|---|---|
| I-4 | http://127.0.0.1:8443 |
| Health | http://127.0.0.1:18080/healthz |
| Ready | http://127.0.0.1:18080/readyz |
| Watch twins | `podman exec -it continuumx-playground_dtpublisher_1 dtpublisher ctl --server http://127.0.0.1:8443 watch devices/` |

If the cloud volume was created before this change, restart cloud once (or re-run bootstrap step 07) so `/var/cx-join/kubeconfig` exists.

---

## Host prep (why sudo is asked)

Containers share the **host kernel**. Under rootless Podman they cannot `modprobe`, so `make run` loads on the host:

- `overlay`
- `br_netfilter`

and sets inotify / bridge / `ip_forward` sysctls.

If `/etc/hosts` has stale names that conflict with this stack (`cloud`, `mqtt-broker`, `firmware-catalog`, `u2deb-cloud`, `u2deb-edge`, …), host prep warns you and can backup the file to `/etc/hosts.backup` and write a clean one. Undo with:

```bash
make revert
```

---

## Access

Default host is `127.0.0.1`. Password for SSH user `user` is `user123`.

| What | How |
|---|---|
| Cloud SSH | `ssh -p 2222 user@127.0.0.1` |
| Edge SSH | `ssh -p 2223 user@127.0.0.1` |
| kubectl | On cloud: `sudo -i` then `kubectl get nodes` |
| ServiceBus UI | http://127.0.0.1:3000 |
| Firmware catalog (OTA) | http://127.0.0.1:3100 |
| CloudCore Router | http://127.0.0.1:9443 |
| NGINX on edge | http://127.0.0.1:8080 |
| MQTT | port `1883` (clients via `podman exec` into the broker) |
| Kubernetes API | https://127.0.0.1:6443 |
| dtpublisher I-4 (optional) | http://127.0.0.1:8443 |
| dtpublisher health (optional) | http://127.0.0.1:18080/healthz |

Re-print everything with:

```bash
make info
```

---

## Demonstrate each function

Step-by-step checks (catalog, both ECU health endpoints, coolant setpoint, tire leak, independent firmware updates, NGINX, ServiceBus) are in [docker-playground-demo.md](docker-playground-demo.md).

To prove each ECU binary was downloaded from the firmware catalog, including a SHA-256 match, follow [docker-firmware-catalog-test.md](docker-firmware-catalog-test.md). Fetch now verifies `X-Firmware-Sha256` (and the `/api/firmwares` digest) before staging a candidate.

---

## Try ServiceBus

```bash
curl -sS -X POST http://127.0.0.1:3000/api/trigger \
  -H 'content-type: application/json' \
  -d '{"msg":"hello via ServiceBus"}'
```

Expect `"ok":true`. Path: host → CloudCore Router → edge ServiceBus → demo app on `:3000`.

---

## MQTT (optional)

Use the broker container (no need to install `mosquitto_sub` / `mosquitto_pub` on the host):

```bash
podman exec -it continuumx-playground_mqtt-broker_1 \
  mosquitto_sub -h 127.0.0.1 -p 1883 -t '#' -v

podman exec continuumx-playground_mqtt-broker_1 \
  mosquitto_pub -h 127.0.0.1 -p 1883 -t 'demo/hello' -m 'hi'
```

---

## End-to-end smoke test

From `docker/`:

```bash
./e2e-cold-test.sh
```

Builds images, does a cold start (`down -v` + `up`), and checks nodes, ServiceBus, both ECUs, catalog SHA matches, twin patches, and NGINX.

---

## Troubleshooting

### `br_netfilter: Operation not permitted` / `systemd-modules-load` failed

Expected inside the containers under rootless Podman. Modules must be loaded on the **host** by `make run` / `host-prep.sh`.

```bash
cd docker
bash ./host-prep.sh
ls /sys/module/overlay /sys/module/br_netfilter
```

### `missing bin/mapper` / `missing bin/ecu` during `make build`

Initialize the runtime submodule first:

```bash
git submodule update --init --recursive
ls bin/mapper/linux-amd64 bin/ecu/linux-amd64
```

### Cloud / edge never become ready

```bash
podman ps -a
podman exec continuumx-playground_cloud_1 journalctl -u cx-bootstrap -n 80 --no-pager
podman exec continuumx-playground_edge_1 journalctl -u cx-bootstrap -n 80 --no-pager
make info
```

First boot needs CloudCore Router on `:9443` and the join token volume. Wait 1–2 minutes before assuming failure.

### Mapper inactive / no DeviceStatus

```bash
podman exec continuumx-playground_edge_1 systemctl status continuumx-virtual-ethernet-mapper --no-pager
podman exec continuumx-playground_edge_1 systemctl status continuumx-virtual-thermal-ecu continuumx-virtual-tire-ecu --no-pager
podman exec continuumx-playground_edge_1 ls -l /etc/kubeedge/dmi.sock /etc/kubeedge/virtual-ethernet-mapper.sock \
  /run/continuumx-virtual-thermal-ecu/ecu.sock /run/continuumx-virtual-tire-ecu/ecu.sock
podman exec continuumx-playground_cloud_1 kubectl get nodes
podman exec continuumx-playground_cloud_1 kubectl get device,devicestatus -n default
podman exec continuumx-playground_edge_1 cat /var/log/cx-mapper-rearm.log
```

The mapper starts after EdgeCore creates `dmi.sock` and both ECU sockets exist. Device manifests are applied after `u2deb-edge` is Ready; the edge then restarts the mapper once so twins register.

### Conflicting `/etc/hosts` names

Stale VirtualBox entries (`192.168.56.x u2deb-cloud`, a bare `cloud` hostname, …) can break resolution. Prefer the prompt from `make run`, or clean manually, then:

```bash
make revert   # only if host-prep created /etc/hosts.backup
```

### Ran everything with `sudo`

Rootful and rootless Podman use different storage. Prefer a normal user. If you mixed modes, remove the rootful containers/volumes and start again as your user with `make prune` / `make run`.

### Need a full reset

```bash
cd docker
make prune
make build
make run
```

### ServiceBus trigger returns not ok

Confirm the demo is up and the router is listening:

```bash
curl -sfS http://127.0.0.1:3000/api/health
podman exec continuumx-playground_cloud_1 ss -lnt | grep 9443
curl -sS -X POST http://127.0.0.1:3000/api/trigger \
  -H 'content-type: application/json' -d '{"msg":"retry"}'
```

---

## Layout (for orientation)

```
docker/
  compose.yaml          # stack definition
  Makefile              # build / run / info / revert
  host-prep.sh          # host modules + sysctls + hosts check
  host-revert.sh        # restore /etc/hosts.backup
  print-info.sh         # connection cheat sheet
  e2e-cold-test.sh      # automated smoke test
  cloud/                # cloud image + bootstrap steps
  edge/                 # edge image + ECU/mapper bootstrap
  firmware-catalog/     # OTA store (seeds bin/ecu)
  mosquitto/            # broker config
  servicebus-demo/      # Next.js demo
```

Mapper binary and device manifests come from the repo root (`bin/mapper/…`, `manifests/samples/devices/`) and are baked into the images at build time. ECU firmware for boot and OTA is served only by `firmware-catalog` from `bin/ecu/linux-amd64/` and `bin/ecu/linux-arm64/` as arch-qualified package names.
