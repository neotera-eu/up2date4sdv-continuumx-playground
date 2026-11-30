# Native ARM64 and heterogeneous Playground validation

This guide supplements the [AMD64 worked example](../README.md#deploy-both-automotive-ecus) and [VM acceptance guide](multi-ecu-vm-validation.md). It requires only the public Playground and its pinned `bin/` submodule. The private development repository is not required. The reference cluster previously demonstrated both architectures; a new runtime commit must still pass native regression before it is treated as accepted. The Docker lab is independent.

| Target | Architecture | Node | Device suffix |
|---|---|---|---|
| VirtualBox | AMD64 | `u2deb-edge` | `001` |
| STM32MP257F-DK2 | ARM64 | `u2deb-edge-mp25-0` | `arm64-001` |

## 1. Prepare and verify the nodes and runtime

Use the [ARM64 EdgeCore guide](stmp257-continuumx-edgecore-arm64-v1.23.md) for the physical board. Do not rejoin an already working EdgeCore, and read its failed-join and `/bin` symlink recovery warnings. The cloud must be reachable over the LAN from the physical board. On the cloud:

```bash
kubectl get nodes -L kubernetes.io/arch
kubectl get device -A -o custom-columns='NS:.metadata.namespace,DEVICE:.metadata.name,NODE:.spec.nodeName'
```

Check that the intended nodes are Ready and have the correct architecture. On the development host:

```bash
git submodule update --init --recursive
git submodule status bin
./scripts/prepare-playground-release.sh --verify --arch amd64
./scripts/prepare-playground-release.sh --verify --arch arm64
```

For ARM64 validation from an AMD64 host install QEMU user-mode as described in [runtime assets](multi-ecu-runtime-assets.md). For ARM64-only deployment, verifying the selected architecture suffices.

## 2. Transfer and install the ARM64 runtime

On the development host, set the board's actual reachable SSH login/address. Do not assume its LAN IP or username. Use a fresh staging directory:

```bash
read -r -p 'Board SSH user@host: ' EDGE_SSH
ARCH=arm64
STAGE=continuumx-playground-stage-arm64
ssh "$EDGE_SSH" "mkdir -p ~/$STAGE/bin/mapper ~/$STAGE/bin/ecu"
scp -r "bin/mapper/linux-$ARCH" "$EDGE_SSH:~/$STAGE/bin/mapper/"
scp -r "bin/ecu/linux-$ARCH" "$EDGE_SSH:~/$STAGE/bin/ecu/"
scp -r config deploy "$EDGE_SSH:~/$STAGE/"
ssh "$EDGE_SSH"
```

On the ARM64 board:

```bash
cd ~/continuumx-playground-stage-arm64
ARCH=arm64
uname -m
getconf LONG_BIT
systemctl is-active edgecore.service
sudo test -S /etc/kubeedge/dmi.sock
for ecu in virtual-thermal-ecu virtual-tire-pressure-ecu; do
  for v in sim-1.0.0 sim-1.1.0; do
    "bin/ecu/linux-$ARCH/$ecu-$v" -version
  done
done
```

Expect `aarch64`, `64`, active EdgeCore, DMI socket and the four correct identities. Verify transfer hashes against the trusted workstation before installing if the transfer/staging environment is not trusted. For a fresh install, first verify that the intended service paths are not already occupied; use the common installation block in [README section 2](../README.md#2-install-both-virtual-ecu-services-and-the-shared-mapper-edge-vm) with `ARCH=arm64` already set. All installed paths are architecture independent. For an existing installation, schedule maintenance: back up active binaries, configuration, services, candidates, persistent ECU state and cloud desired values; confirm no activation is running; stop the mapper and both ECU services before replacing executable files. Preserve the currently running firmware versions rather than resetting to `sim-1.0.0` unless that is intentional. Restart the ECU services first; never delete persistent state or restart EdgeCore for this exercise. If the installed hashes already match the pinned runtime, replacement is unnecessary. The AMD64 procedure remains in the README.

## 3. Register the ARM64 Devices (cloud)

From the development host, copy the two byte-identical shared model copies and the **ARM64-specific** instances into a separate cloud directory. The SSH login below is the original VM reference; adapt to your environment.

```bash
M=manifests/samples/devices
ssh user@192.168.56.10 'mkdir -p ~/continuumx-demo-arm64'
scp "$M/linux-arm64/thermal-device-model.yaml" "$M/linux-arm64/tire-pressure-device-model.yaml" \
    "$M/linux-arm64/thermal-device-instance.yaml" "$M/linux-arm64/tire-pressure-device-instance.yaml" \
    user@192.168.56.10:~/continuumx-demo-arm64/
```

On the cloud, inspect the manifests and existing resources first:

```bash
cd ~/continuumx-demo-arm64
grep -E '^  name:|nodeName:|endpoint:' *-device-instance.yaml
kubectl get devicemodel,device -n default
```

Both instances must target `u2deb-edge-mp25-0`; their resource names/endpoints are `automotive-thermal-ecu-fw-arm64-001` and `automotive-tire-pressure-ecu-fw-arm64-001`. For missing models/Devices only, run the applicable `kubectl create` commands. Reuse compatible models already present. Do not reapply default desired values over existing Devices. If an instance exists at the wrong node, back up its desired state, ensure no activation is in progress and stop the affected mapper before correcting just that instance; do not delete the AMD64 Devices.

```bash
# Execute only commands for resources confirmed missing.
kubectl create -f thermal-device-model.yaml
kubectl create -f tire-pressure-device-model.yaml
kubectl create -f thermal-device-instance.yaml
kubectl create -f tire-pressure-device-instance.yaml
```

On the ARM64 board, after both Devices exist, restart only the mapper if registration preceded their creation; inspect logs for both ARM64 names. Do this before capturing the firmware baseline. On the cloud:

```bash
kubectl get device -n default -o custom-columns='DEVICE:.metadata.name,NODE:.spec.nodeName'
kubectl get devicestatus -n default
```

For a heterogeneous deployment there must be exactly the four expected demo Devices (other unrelated Devices may exist), with two per edge. No duplicate identity, wrong node or duplicate ECU binding. Observe fresh reporting for all four. Repeat the following on the cloud after at least one collection interval:

```bash
for suffix in 001 arm64-001; do
  for ecu in thermal tire-pressure; do
    dev=automotive-$ecu-ecu-fw-$suffix
    echo "=== $dev ==="
    kubectl get devicestatus "$dev" -n default -o json | jq -r '
      "resourceVersion=\(.metadata.resourceVersion)",
      (.status.twins[]? | select(.propertyName == "firmwareVersion" or .propertyName == "coolantTemperature" or .propertyName == "frontLeftPressure") |
        "\(.propertyName)=\(.reported.value // "-") timestamp=\(.reported.metadata.timestamp // "-")")'
  done
done
```

On an ARM64-only or AMD64-only cluster select just the deployed suffix.

## 4. Controls and independent firmware tests

Use the existing [device twin exercises](../README.md#use-the-device-twins), replacing the AMD64 Device names with the ARM64 names for the board. The following helper can be used on the cloud for either architecture, with the corresponding Device suffix. Check node assignment and save original desired values first.

```bash
SUFFIX=arm64-001   # or 001 for AMD64
THERMAL=automotive-thermal-ecu-fw-$SUFFIX
TIRE=automotive-tire-pressure-ecu-fw-$SUFFIX
patch_property() {
  local dev=$1 name=$2 value=$3 index
  index=$(kubectl get device "$dev" -n default -o json | jq -er --arg name "$name" '.spec.properties | to_entries[] | select(.value.name == $name) | .key') || return 1
  kubectl patch device "$dev" -n default --type=json -p="$(jq -nc --arg i "$index" --arg n "$name" --arg v "$value" '[{op:"test",path:("/spec/properties/"+$i+"/name"),value:$n},{op:"replace",path:("/spec/properties/"+$i+"/desired/value"),value:$v}]')"
}
patch_property "$THERMAL" targetCoolantTemperature 63.0
# Inspect target and reported value, then exercise tire leak as described in README.
```

Use the following commands **one at a time**, waiting for actual version confirmation before the next operation. Begin from `sim-1.0.0` for both Devices, or adjust the order to the running versions. Repeat three full cycles on each edge. Record the three PIDs on **both** hosts before and after each operation, using the README [PID procedure](../README.md#1-record-process-ids-edge-vm). Only the target ECU PID should change. Confirm the non-target ECUs continue reporting throughout. Check the target local `/v1/health`, desired and reported firmware using the README procedure. Matching `observedDesired` alone does not prove activation.

```bash
patch_property "$TIRE" firmwareVersion sim-1.1.0
# Wait and verify before issuing the next command.
patch_property "$TIRE" firmwareVersion sim-1.0.0
# Wait and verify.
patch_property "$THERMAL" firmwareVersion sim-1.1.0
# Wait and verify.
patch_property "$THERMAL" firmwareVersion sim-1.0.0
```

If a later operation stalls, capture logs and desired/reported/health values before considering a mapper-only restart. See [troubleshooting](virtual-ecu-firmware-update-troubleshooting.md). Do not restart while activation is in progress; count restart-dependent recovery separately from uninterrupted success. Restore intended control values afterward; leaked pressure remains persisted.

## 5. Acceptance record

Record the parent commit, `git -C bin rev-parse HEAD`, release metadata, the two node names/architectures, four Device identities, health and reporting evidence, firmware versions/PIDs for each operation and any recovery. A successful native test is distinct from CI archive-integrity tests. Coordinate the Docker clean build with its maintainer; these tests do not validate its firmware-catalog path.
