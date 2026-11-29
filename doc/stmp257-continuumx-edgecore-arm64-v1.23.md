# ContinuumX v1.23: ARM64 EdgeCore installation and configuration

**Project:** UP2DATE4SDV / ContinuumX Playground  
**Reference platform:** STMicroelectronics STM32MP257F-DK2  
**Reference OS:** Debian 13 (Trixie), ARM64  
**Revision:** 2026-11-29 draft for integration into the playground documentation

## 1. Overview

ContinuumX is Neotera's distribution of the CNCF KubeEdge project. It extends containerized application orchestration and device management from Kubernetes to edge platforms. An ARM64 device runs EdgeCore as a host systemd service and containerd as its Container Runtime Interface (CRI) implementation. The cloud-side Kubernetes cluster and CloudCore are assumed to be installed and operational.

```mermaid
flowchart LR
    subgraph Cloud[Cloud node: u2deb-cloud.lan]
        K8S[Kubernetes control plane] <--> CC[CloudCore]
    end
    subgraph Edge[ARM64 edge node: STM32MP257F-DK2]
        EC[EdgeCore] -->|CRI Unix socket| CT[containerd / runc]
        CT --> P[Pod sandboxes and application containers]
        OS[Debian 13 / ARM64 Linux]
    end
    CC <-->|CloudHub / EdgeHub| EC
    REG[Container registries] -->|Image pulls| CT
```

This guide applies to other ARM64 Linux boards with compatible kernel features, systemd and a supported container runtime. Board-specific boot, BSP, networking and storage configuration are outside its scope.

## 2. Reference configuration

| Component | Reference value |
| --- | --- |
| Board | STM32MP257F-DK2 |
| CPU architecture | `aarch64` / `arm64` |
| OS | Debian 13.8 (Trixie) |
| Linux kernel | ST-based 6.6.78 |
| ContinuumX release | v1.23.0 (reported build: v1.23.0-cx) |
| Embedded Kubelet | v1.32.10 |
| containerd | 2.4.2 |
| runc | 1.5.3 |
| crictl | v1.37.0 |
| Runtime endpoint | `unix:///run/containerd/containerd.sock` |
| Snapshotter | `overlayfs` |
| Cgroup driver | `systemd` |
| Pod sandbox image | `registry.k8s.io/pause:3.10.2` |
| Installation image | `docker.io/neotera/installation-package:v1.23.0` |
| Cloud host | `u2deb-cloud.lan` |
| Example edge node name | `u2deb-edge-mp25-0` |

These versions were observed on the recovered reference board, not a universal compatibility matrix. Use matching CloudCore and EdgeCore releases and a CRI v1-capable runtime; for new deployments prefer a tested version set and a crictl release aligned with the embedded Kubernetes minor version where available. Application images must also support `linux/arm64`.

## 3. Prepare the ARM64 board

Unless otherwise specified, execute commands on the **edge board as root** (`sudo -i` where available). Maintain serial-console access on embedded boards, especially when changing networking or filesystem configuration.

### 3.1. Verify the operating system

```bash
uname -m
uname -r
cat /etc/os-release
dpkg --print-architecture
ps -p 1 -o comm=
free -h
df -h / /var/lib
findmnt -T /
findmnt -T /usr
ls -ld /bin /sbin /lib
```

Expected: `aarch64`, `arm64`, systemd as PID 1 and a writable persistent root filesystem. On Debian 13, `/bin`, `/sbin` and `/lib` are normally symlinks into `/usr`. Do not continue if they are missing or the filesystem is unexpectedly read-only.

On the STM32MP257, device numbers such as `/dev/mmcblk0` and `/dev/mmcblk2` can differ between images/boot arrangements. Verify `/etc/fstab` with `lsblk -f`, `blkid` and `findmnt --verify --verbose`. Prefer the actual root partition's UUID/PARTUUID rather than a hard-coded device number; do not copy another board's identifiers.

### 3.2. Set a unique hostname

For the first STM32MP257 board:

```bash
hostnamectl set-hostname u2deb-edge-mp25-0
hostnamectl --static
```

Use a unique hostname for each additional board (e.g. `u2deb-edge-mp25-1`). If `/etc/hosts` contains a `127.0.1.1` entry for the old hostname, update it accordingly. Do not duplicate node names already registered in Kubernetes.

### 3.3. Install prerequisite utilities

```bash
apt-get update
apt-get install -y ca-certificates curl jq iproute2 iptables kmod \
    procps util-linux netcat-openbsd tar gzip file
```

Optional: install `openssh-server` for remote administration if needed. Configure SSH according to local security policy; do not enable password-based root login solely for this installation.

### 3.4. Check network connectivity and clock

```bash
ip -br addr
ip route
timedatectl status
getent ahostsv4 registry.k8s.io
getent ahostsv4 registry-1.docker.io
curl -IL --connect-timeout 10 https://registry.k8s.io/v2/
```

An HTTP redirect or authentication response can still indicate successful connectivity. Ensure DNS, default routing, registry HTTPS access and time synchronization are working. Correct clock errors before TLS-based enrollment.

Prefer wired Ethernet for installation if available. On Wi-Fi, `iw dev` and `iw dev wlan0 link` (adjust interface name, install `iw` if necessary) can help identify weak signal or disconnections. A slow or unstable connection can interrupt sandbox image downloads during `cxadm join`.

## 4. Configure the CloudCore endpoint

On the **cloud host**, identify the LAN address reachable by the edge board (not an internal KIND/Docker bridge or VM NAT address):

```bash
ip -br addr
ip route
```

On the **edge board**, back up and edit `/etc/hosts`:

```bash
cp -a /etc/hosts /etc/hosts.before-continuumx
editor /etc/hosts
```

Add or update one entry, substituting the actual LAN address:

```text
# ContinuumX CloudCore: update this address if the cloud host IP changes
192.168.1.100   u2deb-cloud.lan u2deb-cloud
```

`192.168.1.100` is an example, not the verified cloud address. Remove obsolete duplicate mappings for the same name. Preserve localhost and other existing entries.

> **Important:** Whenever the IP address of `u2deb-cloud.lan` changes, update the `/etc/hosts` entry on every edge node using this static mapping. A DHCP reservation or managed DNS record is preferable for long-running deployments. Also verify the CloudCore advertised endpoint, published ports and certificate identities; changing `/etc/hosts` alone does not repair certificates or settings that embed the previous IP address.

Validate resolution and cloud port reachability:

```bash
getent ahostsv4 u2deb-cloud.lan
nc -vz -w 5 u2deb-cloud.lan 10000
nc -vz -w 5 u2deb-cloud.lan 10002
```

Typical upstream KubeEdge ports: TCP 10000 (CloudHub WebSocket) and TCP 10002 (HTTPS certificate/bootstrap endpoint). Use the actual exposed ports configured by the cloud installation. QUIC (typically UDP 10001) and CloudStream (typically TCP 10003/10004) are deployment-dependent. Do not expose unnecessary ports publicly. For KIND or VM deployments ensure the required ports are published/routed onto the LAN.

CloudCore certificates must cover the advertised identity used by the edge node, as required by the release. If `cxadm` accepts only numeric IP addresses, use the address resolved from `u2deb-cloud.lan` for enrollment and confirm the generated EdgeCore endpoint/certificate configuration with the cloud guide. Do not disable TLS verification.

## 5. Prepare Linux kernel and networking

### 5.1. Swap and cgroups

```bash
swapon --show
stat -fc %T /sys/fs/cgroup
cat /sys/fs/cgroup/cgroup.controllers 2>/dev/null
```

For the standard deployment, disable swap if it is active and no explicit Kubelet swap configuration has been agreed:

```bash
swapoff -a
```

Review `/etc/fstab` and any zram/swap services to persist the change if required. Do not disable unrelated filesystem mounts. The expected cgroup layout on modern Debian is cgroup v2 (`cgroup2fs`). Ensure the required CPU, memory and PID controllers are present.

### 5.2. Kernel modules

```bash
modprobe overlay
modprobe br_netfilter
```

Persist module loading where the features are modular:

```bash
cat > /etc/modules-load.d/continuumx.conf <<'MODULES'
overlay
br_netfilter
MODULES
```

On a vendor BSP kernel, features may be compiled in rather than built as modules. Check `/proc/config.gz` (if available) or `/boot/config-$(uname -r)` for `CONFIG_OVERLAY_FS`, `CONFIG_BRIDGE_NETFILTER`, `CONFIG_CGROUPS`, `CONFIG_MEMCG`, namespaces, veth, bridge and required netfilter features. A missing required kernel feature may require a BSP/kernel rebuild; `modprobe` or sysctl cannot add it. Built-in features do not need a modules-load entry.

### 5.3. Persistent sysctl settings

```bash
cat > /etc/sysctl.d/99-continuumx.conf <<'SYSCTL'
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
SYSCTL

sysctl --system
sysctl net.ipv4.ip_forward
sysctl net.bridge.bridge-nf-call-iptables
sysctl net.bridge.bridge-nf-call-ip6tables
```

Investigate missing keys or module failures before enabling a workload that depends on them. IPv4 forwarding and bridge netfilter settings are intended for the cluster's container networking, subject to the chosen CNI/firewall policy; do not relax unrelated host security settings.

## 6. Install and configure containerd

### 6.1. Install the runtime and CLI tools

Use one installation method consistently. Check available Debian packages first:

```bash
apt-cache policy containerd runc
```

If the distro packages meet the ContinuumX release requirements:

```bash
apt-get install -y containerd runc
```

Alternatively, use the version and trusted ARM64 packages specified in the playground installation guide or install matching upstream release binaries with their official service unit. Do not mix a distro-managed containerd with manually installed duplicate binaries or conflicting `containerd.io` packages. The package above may differ from the observed 2.4.2 runtime.

Install `crictl` from the official [cri-tools releases](https://github.com/kubernetes-sigs/cri-tools/releases) if it is not already available. For example, select the ARM64 release corresponding to embedded Kubernetes v1.32:

```bash
CRICTL_VERSION=v1.32.0
curl -fL --retry 5 -O \
  "https://github.com/kubernetes-sigs/cri-tools/releases/download/${CRICTL_VERSION}/crictl-${CRICTL_VERSION}-linux-arm64.tar.gz"
# Verify the archive against the official published checksum before extracting.
tar -tzf "crictl-${CRICTL_VERSION}-linux-arm64.tar.gz"
tar -xzf "crictl-${CRICTL_VERSION}-linux-arm64.tar.gz" -C /usr/local/bin crictl
```

```bash
containerd --version
runc --version
crictl --version
systemctl cat containerd.service
```

### 6.2. Configure containerd

For a fresh runtime, generate the default configuration only if one does not exist. Preserve existing settings on an already configured node.

```bash
install -d /etc/containerd
if [ ! -s /etc/containerd/config.toml ]; then
    containerd config default > /etc/containerd/config.toml
fi
cp -a /etc/containerd/config.toml /etc/containerd/config.toml.before-continuumx
editor /etc/containerd/config.toml
```

Confirm that `cri` is not disabled. Modify existing keys/tables rather than appending duplicate TOML tables. Use the configuration layout matching the runtime version.

**containerd 2.x, config version 3 (reference configuration):**

```toml
version = 3

[plugins.'io.containerd.cri.v1.images'.pinned_images]
  sandbox = 'registry.k8s.io/pause:3.10.2'

[plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.runc.options]
  SystemdCgroup = true
```

**containerd 1.x, config version 2 (alternative):**

```toml
version = 2

[plugins."io.containerd.grpc.v1.cri"]
  sandbox_image = "registry.k8s.io/pause:3.10.2"

[plugins."io.containerd.grpc.v1.cri".containerd.runtimes.runc.options]
  SystemdCgroup = true
```

The snippets illustrate keys to edit, not complete configuration files. Retain the runtime's default `overlayfs` snapshotter unless the board requires another supported snapshotter. Keep EdgeCore's cgroup driver consistent with containerd. If the cloud guide specifies another pause image, use the agreed image consistently in the config and pre-pull step.

Validate and start the service (restarting an existing runtime can disrupt workloads):

```bash
containerd config dump | grep -Ei 'sandbox_image|pinned_images|sandbox =|SystemdCgroup|snapshotter|disabled_plugins'
systemctl enable containerd.service
systemctl restart containerd.service
systemctl is-active containerd.service
ctr plugins ls | grep -E 'cri|overlayfs'
```

### 6.3. Configure crictl and check CRI

Back up an existing `/etc/crictl.yaml` before editing. Example:

```bash
cat > /etc/crictl.yaml <<'CRI'
runtime-endpoint: unix:///run/containerd/containerd.sock
image-endpoint: unix:///run/containerd/containerd.sock
timeout: 120
CRI

crictl info | jq '.status'
crictl images
```

`RuntimeReady` should be true. If `NetworkReady` is false with `NetworkPluginNotReady`, inspect `/etc/cni/net.d`, `/opt/cni/bin` and the selected cluster networking approach. The reference Mosquitto pod uses host networking; ordinary pods may require an installed/configured CNI compatible with KubeEdge. Do not install an arbitrary second CNI or disregard a networking error for general workloads. Coordinate CNI/EdgeMesh configuration with the cloud deployment guide.

## 7. Pre-pull the pause and installation images (recommended)

**Always pre-pull the configured pod sandbox image before attempting enrollment**, especially on embedded nodes and slow or unstable links. This is a recommended preventive measure, not a fundamental requirement on a reliable network.

First confirm the effective sandbox image:

```bash
containerd config dump | grep -Ei 'sandbox_image|sandbox ='
```

For the reference configuration:

```bash
crictl -r unix:///run/containerd/containerd.sock --timeout 300 \
    pull registry.k8s.io/pause:3.10.2

crictl -r unix:///run/containerd/containerd.sock --timeout 600 \
    pull docker.io/neotera/installation-package:v1.23.0

crictl -r unix:///run/containerd/containerd.sock images
```

The installation image tag must match the one requested by the selected `cxadm` release. Pulling it in advance is also recommended when connectivity is limited. For a runtime configured to use a different pause reference, substitute that exact reference; downloading another tag does not satisfy the configured image name. Containerd chooses the ARM64 variant of multi-platform images automatically.

```bash
crictl inspecti registry.k8s.io/pause:3.10.2 | jq '.status | {id,repoTags,repoDigests}'
ctr -n k8s.io images ls
```

If a pull fails, resolve DNS/routing/registry access first and retry the pull separately. If needed, use a trusted registry mirror with matching image content and configured references. Do not repeatedly invoke `cxadm join` while required images cannot be fetched.

> The pause image is the pod sandbox infrastructure image, **not Kubelet**. Pulling it does not install Kubelet or start a pod. EdgeCore already incorporates Kubelet functionality; do not install a separate Kubernetes Kubelet or run `kubeadm join` for this procedure.

## 8. Install ContinuumX cxadm (ARM64)

Obtain the matching **Linux ARM64** `cxadm` binary/archive from the [ContinuumX releases](https://github.com/neotera-eu/continuumx/releases) or build it using the project instructions. Do not use the AMD64 artifact from a VM guide or substitute the upstream KubeEdge installation image for the Neotera image. Exact archive filenames/download links must be taken from the chosen release; they were not verified during preparation of this draft.

After extracting the release archive, from the directory containing its `cxadm` executable:

```bash
file ./cxadm
# Expected: ELF 64-bit ... ARM aarch64
install -m 0755 ./cxadm /usr/local/bin/cxadm
command -v cxadm
cxadm --help
cxadm join --help
```

Verify the downloaded release/checksum and that the CLI release corresponds to the cloud deployment. The version of the repository tag (`v1.23.0-cx`) and the installation image tag (`v1.23.0`) can differ; use the conventions of the selected release rather than assuming they are interchangeable.

## 9. Join the ContinuumX cluster

### 9.1. Obtain the enrollment token (cloud node)

On `u2deb-cloud.lan`, use the administrative environment that has access to Kubernetes and the running CloudCore:

```bash
kubectl get nodes -o wide
kubectl get pods -A | grep -i cloudcore
cxadm gettoken
```

The token command follows the upstream CLI convention; check `cxadm gettoken --help` and the cloud installation guide for any required kubeconfig or namespace option. Treat the token as a secret. Do not commit it to documentation or leave it in shell history/logs.

### 9.2. Final pre-join checks (edge board)

```bash
getent ahostsv4 u2deb-cloud.lan
systemctl is-active containerd.service
crictl images
crictl ps -a
crictl pods
ls -ld /bin /sbin /lib
```

On a clean node there should be no unexplained installation leftovers. If a previous join failed, follow [Section 11](#11-recover-from-a-failed-join-before-retrying) **before** proceeding. If the node is already enrolled and EdgeCore is running, do not join again merely to validate the installation.

### 9.3. Execute join (edge board)

The following is a **release-specific example using upstream-compatible flags**. Confirm that the installed `cxadm join --help` exposes these flags (or their ContinuumX equivalents), and that the installation image is `neotera/installation-package:v1.23.0`. In particular, check the exact version and image repository options. If the release defaults already select the correct image, use the documented defaults.

```bash
read -r -s -p 'ContinuumX join token: ' CX_TOKEN; echo

cxadm join \
    --cloudcore-ipport=u2deb-cloud.lan:10000 \
    --token="$CX_TOKEN" \
    --kubeedge-version=v1.23.0 \
    --image-repository=neotera \
    --remote-runtime-endpoint=unix:///run/containerd/containerd.sock \
    --cgroupdriver=systemd

JOIN_RC=$?
unset CX_TOKEN
echo "Join exit status: $JOIN_RC"
```

Use the cloud port actually exposed on the LAN. If hostname endpoints are not accepted by the CLI, resolve the hostname and use its current LAN IP, subject to the certificate/endpoint considerations in Section 4. The example uses the standard upstream flag name `--kubeedge-version`, which may have been renamed by ContinuumX; inspect the installed binary rather than guessing. The token can be visible in the running process arguments; run the command on a trusted host and avoid capturing the invocation in diagnostics.

If the join returns nonzero, stop and follow Section 11. Do not immediately rerun the command.

## 10. Verify the installation

### 10.1. Edge board

```bash
systemctl status edgecore.service --no-pager
systemctl is-enabled edgecore.service
systemctl is-active containerd.service
journalctl -u edgecore.service -b -n 100 --no-pager
crictl ps -a
crictl pods
ls -ld /bin /sbin /lib
```

Use `systemctl cat edgecore.service` to locate the binary and configuration. The observed reference binary is `/usr/local/bin/edgecore`; the upstream configuration commonly resides under `/etc/kubeedge/config/edgecore.yaml`. Verify the actual path and cloud endpoint before editing. Do not share token or private key material.

### 10.2. Cloud node

```bash
kubectl get nodes -o wide
kubectl describe node u2deb-edge-mp25-0
kubectl get pods -A -o wide \
    --field-selector spec.nodeName=u2deb-edge-mp25-0
```

The node should become `Ready`, report `arm64` architecture and `containerd://...` runtime. In the reference deployment, the `continuumx` namespace includes an `edge-eclipse-mosquitto` DaemonSet using a host-network pod. Verify its status if the same component is deployed. An image or workload can have architecture-specific constraints; select a multi-architecture workload for testing.

### 10.3. Optional ARM64 smoke test

Run on the cloud node only if permitted in the playground and host-network pods are acceptable. This verifies targeted image execution independently of ordinary CNI networking. Change the node selector for other devices.

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: continuumx-arm64-smoke
  namespace: default
spec:
  nodeSelector:
    kubernetes.io/hostname: u2deb-edge-mp25-0
    kubernetes.io/arch: arm64
  hostNetwork: true
  restartPolicy: Never
  containers:
    - name: smoke
      image: busybox:1.36
      command: ["sh", "-c", "uname -m; sleep 60"]
```

Save as `arm64-smoke.yaml`, then:

```bash
kubectl apply -f arm64-smoke.yaml
kubectl get pod continuumx-arm64-smoke -o wide
kubectl logs continuumx-arm64-smoke
kubectl delete -f arm64-smoke.yaml
```

Expected output: `aarch64`. Cloud-side `kubectl logs` depends on the CloudStream setup; if unavailable, inspect the container with `crictl logs <container-id>` on the edge. For a standard CNI workload, perform a separate test without `hostNetwork` after the networking layer is configured. A host-network test alone does not establish pod-to-pod networking readiness.

## 11. Recover from a failed join before retrying

### 11.1. Recognize the initial failure

Observed during STM32MP257 installation:

```text
"RunPodSandbox from runtime service failed"
err="rpc error: code = DeadlineExceeded desc = stream terminated by RST_STREAM with error code: CANCEL"
Error: edge node join failed: copy resources failed: rpc error: code = DeadlineExceeded desc = stream terminated by RST_STREAM with error code: CANCEL
```

This is a timeout at the CRI sandbox creation stage, not proof of an incorrect image. In the reference incident, containerd's journal explicitly reported failure to pull `registry.k8s.io/pause:3.10.2` at the corresponding time. Manually pre-pulling the configured pause image resolves this particular download prerequisite, as described in Section 7. Other failures can involve DNS, CNI, runtime or storage; inspect the logs rather than assuming all deadlines have the same cause.

### 11.2. Known critical failure: host `/bin` disappears

An interrupted installation can leave temporary CRI containers/sandboxes, including an exited installation-package container with an empty `logPath`. In the observed ContinuumX v1.23 deployment, EdgeCore's embedded Kubelet garbage collection repeatedly attempted to clean this container. The log cleanup constructed a wildcard pattern from the empty path while EdgeCore was executing from `/`, resulting in unintended removal of the host `/bin` symlink.

Observed recurring error:

```text
kuberuntime_gc.go:150] "Failed to remove container"
err="failed to remove container \"<installation-container-id>\" log \"dev\": remove dev: device or resource busy"
```

The operation retried at roughly 60-second intervals. Stopping EdgeCore stopped the disappearance of `/bin`. Removing the obsolete installation leftovers and restarting EdgeCore restored normal cluster operation and preserved `/bin`.

This failure may also remove other root-level files, symlinks or empty directories preceding the first removal failure; it is not limited to SSH. Do not restart EdgeCore with the suspect leftovers present.

### 11.3. Stop EdgeCore and collect evidence

Use the serial console or an existing working shell. If `/bin` is missing, execute commands using absolute paths under `/usr/bin` or `/usr/sbin` when necessary. Do not close the existing session until access is restored. Stopping EdgeCore interrupts orchestration; schedule maintenance if this is an operational node.

```bash
systemctl stop edgecore.service
systemctl is-active edgecore.service
systemctl is-active containerd.service
pgrep -a -x edgecore
```

If EdgeCore was never installed, the stop command may report that the unit does not exist. Confirm no EdgeCore or join process is still running before cleanup. Keep containerd running.

```bash
umask 077
mkdir -p /root/continuumx-diagnostics
journalctl -u containerd.service -b --no-pager > /root/continuumx-diagnostics/containerd.log
journalctl -u edgecore.service -b --no-pager > /root/continuumx-diagnostics/edgecore.log
crictl ps -a
crictl pods
ctr -n k8s.io containers list
```

If the failure occurred during a previous boot, use `journalctl -u containerd.service --since ... --until ...` for the relevant period, where persistent logs are available. Redact credentials before sharing.

### 11.4. Restore the Debian symlink (only if missing)

```bash
if [ ! -e /bin ] && [ ! -L /bin ]; then
    /usr/bin/ln -sT usr/bin /bin
fi
ls -ld /bin /sbin /lib
ls -l /bin/bash
```

If `/bin` exists but is a directory or an unexpected/broken symlink, stop and investigate; do not overwrite it blindly. A manually recreated link is not a permanent fix while the faulty GC is active.

### 11.5. Identify the specific installation leftovers

```bash
crictl ps -a
crictl pods

for id in $(crictl ps -a -q); do
    crictl inspect "$id" | jq '.status | {
        id, name: .metadata.name, image: .image.image,
        state, logPath, labels
    }'
done
```

On the reference board the suspect container had image `docker.io/neotera/installation-package:v1.23.0`, name `container`, state `CONTAINER_EXITED`, empty `logPath` and empty labels. Its associated installation sandbox was named `edgecore` in the `continuumx` namespace. The normal MQTT container had a valid `/var/log/pods/...` log path.

IDs differ between installations. Do not reuse the IDs from the reference incident and do not assume that every stopped container belongs to the failed join.

### 11.6. Remove only verified obsolete resources

Identify IDs from `crictl ps -a` and `crictl pods`, cross-check the pod association and inspect the metadata. Replace the placeholders below with actual IDs. If more than one failed attempt exists, inspect each independently.

```bash
INSTALL_CONTAINER='<obsolete-installation-container-id>'
INSTALL_SANDBOX='<associated-installation-sandbox-id>'

crictl inspect "$INSTALL_CONTAINER" \
    > /root/continuumx-diagnostics/installation-container.json
crictl inspectp "$INSTALL_SANDBOX" \
    > /root/continuumx-diagnostics/installation-sandbox.json
crictl ps -a --pod "$INSTALL_SANDBOX"
```

Only after confirming that the container is obsolete and belongs to the failed installation, remove it directly through CRI. If it is still running, first ensure no installation is in progress, then stop that specific container with `crictl stop "$INSTALL_CONTAINER"` and inspect again.

```bash
crictl rm "$INSTALL_CONTAINER"
crictl ps -a --pod "$INSTALL_SANDBOX"
```

If the sandbox is confirmed obsolete and has **no remaining containers**, stop and remove it:

```bash
crictl stopp "$INSTALL_SANDBOX"
crictl rmp "$INSTALL_SANDBOX"
crictl ps -a
crictl pods
crictl images
```

If only an obsolete sandbox exists, inspect it and verify its empty container list before executing the sandbox commands. If any command fails, investigate before proceeding. Preserve legitimate application containers, MQTT resources, cached images, configuration, certificates and node identity. Never use blanket `crictl rm -a`, `crictl rmp -a`, manual deletion of `/var/lib/containerd`, or an unconditional `cxadm reset` as a first recovery action.

Direct CRI removal bypasses the implicated EdgeCore log cleanup path. It is not equivalent to deleting the installation image, which can remain cached for future installation attempts.

### 11.7. Check host integrity before restarting

```bash
ls -la /
ls -ld /bin /sbin /lib
for p in /bin /boot /dev /etc /home /lib /media /mnt /opt /proc /root /run /sbin /srv /sys /tmp /usr /var; do
    if [ ! -e "$p" ] && [ ! -L "$p" ]; then
        echo "MISSING: $p"
    fi
done

dpkg --verify base-files bash
dpkg --audit
findmnt --verify --verbose
```

Some directories may be intentionally absent in a minimal BSP image. Compare against a healthy board/root filesystem of the same image. `dpkg --verify` does not fully verify directories or symlinks. Investigate unexpected damage before restarting; restore from a known-good backup or package/image as appropriate. Do not run filesystem repair tools on a mounted root filesystem.

### 11.8. Decide whether to retry enrollment or restart EdgeCore

- **Already enrolled:** if the previous attempt ultimately registered the node and created a usable service/configuration, restart the existing EdgeCore after targeted cleanup and host-integrity checks. A repeat join is not required. This is the path that successfully recovered the STM32MP257 reference board.
- **Not enrolled:** if installation failed before usable EdgeCore setup, keep EdgeCore stopped, pre-pull the expected images (Section 7), inspect the cloud-side node state and use the documented join command with a valid token. Check for partial configuration and certificates first. If the CLI refuses because of a partial installation, follow the version-specific documented repair/reset process after backing up configuration and verifying whether the cloud node object is stale; do not indiscriminately erase state.

For an already enrolled node, once the obsolete resources and any other suspicious empty log paths have been reviewed:

```bash
systemctl start edgecore.service
systemctl status edgecore.service --no-pager
```

Monitor at least five minutes (run in Bash). This stops EdgeCore if `/bin` becomes invalid; it is an observation aid, not a guarantee against collateral damage.

```bash
for ((i=0; i<300; i++)); do
    if [[ ! -L /bin || ! -x /bin/bash ]]; then
        echo "$(date -Is) ERROR: /bin invalid; stopping EdgeCore"
        systemctl stop edgecore.service
        break
    fi
    if (( i % 30 == 0 )); then
        echo "$(date -Is) /bin -> $(readlink /bin)"
    fi
    sleep 1
done
systemctl is-active edgecore.service
ls -ld /bin
journalctl -u edgecore.service --since '10 minutes ago' --no-pager | \
    grep -Ei 'failed to remove|garbage|ContainerGC|logPath' || true
```

Repeat the cloud-side validation in Section 10. Once stable, a controlled reboot can verify persistent configuration; preserve console access and check node readiness and symlinks again.

### 11.9. Permanent remediation (ContinuumX maintainers)

The successful targeted cleanup is a workaround, not a source-level fix. The relevant vendored Kubernetes log manager is expected at:

```text
vendor/k8s.io/kubernetes/pkg/kubelet/logs/container_log_manager.go
```

Review `Clean()` in the exact deployed revision. Prevent filesystem globbing/removal on an empty or unsafe log path; restrict cleanup to approved container-log locations, handle symlinks/path traversal and glob metacharacters safely, and test that unrelated host files cannot be removed. Review `cxadm` installation-resource cleanup on success, failure and cancellation. Add regression tests for interrupted joins and empty CRI log paths. Until a fix is validated and deployed, inspect failed-join leftovers before restarting or attempting another join.

## 12. Deployment checklist

- [ ] ARM64 OS, suitable kernel, persistent writable filesystem, healthy merged `/usr` layout.
- [ ] Unique hostname, stable network connectivity and synchronized clock.
- [ ] `/etc/hosts` resolves `u2deb-cloud.lan` to the current reachable cloud IP.
- [ ] Required CloudCore ports are reachable and certificates/advertised identities agree.
- [ ] Kernel modules/features, swap policy, sysctl and cgroups configured.
- [ ] containerd active, CRI enabled, cgroup driver agreed with EdgeCore.
- [ ] Expected pause and ContinuumX installation images pre-pulled successfully.
- [ ] Correct ARM64 `cxadm` release and verified CLI flags.
- [ ] No residual failed installation resources before join/retry.
- [ ] EdgeCore active, node `Ready`, expected workloads running, `/bin` intact.
- [ ] Operational validation completed; ordinary CNI networking tested if required.

