#!/usr/bin/env bash
# Verify an already-imported, self-contained Multi-ECU runtime release.
# The private build process creates SHA256SUMS; this verifier MUST NOT rewrite it.
# Existing legacy files and the separately maintained docker/ tree are out of scope.
set -euo pipefail

usage() {
  cat <<'HELP'
Usage: ./scripts/prepare-playground-release.sh [--verify] [--arch amd64|arm64]

Verify the pinned Multi-ECU runtime for the selected architecture (default: amd64):
  * exact release checksum inventory (16 files)
  * hashes of every delivered artifact, including metadata
  * Linux target ELF binaries and their firmware version identities (native or QEMU)
  * executable permissions, required metadata, and canonical paths

This is a read-only verification step. It never generates or changes SHA256SUMS.
HELP
}

arch=amd64
while [[ $# -gt 0 ]]; do
  case "$1" in
    --verify) shift ;;
    --arch) [[ $# -ge 2 ]] || { usage >&2; exit 2; }; arch=$2; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done
case "$arch" in amd64|arm64) ;; *) usage >&2; exit 2 ;; esac

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT"

fail() { printf 'Release verification FAILED: %s\n' "$*" >&2; exit 1; }
for tool in sha256sum file grep cmp; do
  command -v "$tool" >/dev/null 2>&1 || fail "Required command not found: $tool"
done

# This is the canonical public runtime inventory produced by the versioned packager.
# Keep legacy files in the checkout but never include them in this manifest.
artifacts=(
  bin/mapper/linux-$arch/virtual-ethernet-mapper
  bin/ecu/linux-$arch/virtual-thermal-ecu-sim-1.0.0
  bin/ecu/linux-$arch/virtual-thermal-ecu-sim-1.1.0
  bin/ecu/linux-$arch/virtual-tire-pressure-ecu-sim-1.0.0
  bin/ecu/linux-$arch/virtual-tire-pressure-ecu-sim-1.1.0
  config/virtual-ethernet-mapper.yaml
  deploy/systemd/continuumx-virtual-ethernet-mapper.service
  deploy/systemd/continuumx-virtual-thermal-ecu.service
  deploy/systemd/continuumx-virtual-tire-ecu.service
  deploy/libexec/activate-virtual-thermal-ecu
  deploy/libexec/activate-virtual-tire-ecu
  manifests/samples/devices/thermal-device-model.yaml
  manifests/samples/devices/thermal-device-instance.yaml
  manifests/samples/devices/tire-pressure-device-model.yaml
  manifests/samples/devices/tire-pressure-device-instance.yaml
  RELEASE-METADATA.txt
)

# Keep the original inventories byte-for-byte. ARM64 YAMLs and root-level
# provenance filenames are mapped to their original archive paths.
sums=SHA256SUMS
metadata=RELEASE-METADATA.txt
if [[ "$arch" == arm64 ]]; then
  sums=SHA256SUMS.arm64
  metadata=RELEASE-METADATA.arm64.txt
fi
local_path() {
  case "$arch:$1" in
    arm64:RELEASE-METADATA.txt) printf '%s\n' "$metadata" ;;
    arm64:manifests/samples/devices/*-device-*.yaml)
      printf 'manifests/samples/devices/linux-arm64/%s\n' "${1##*/}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}
[[ -f "$sums" && -s "$sums" && ! -L "$sums" ]] || fail "Missing, empty or linked checksum manifest: $sums"

declare -A expected=() seen=()
for path in "${artifacts[@]}"; do
  expected["$path"]=1
  local_file=$(local_path "$path")
  [[ -f "$local_file" && -s "$local_file" && ! -L "$local_file" ]] || fail "Missing, empty or linked release artifact: $local_file (initialize bin submodule and import release metadata)"
done

# Validate the original paths before reading any checksummed file.
count=0
while IFS= read -r line || [[ -n "$line" ]]; do
  [[ "$line" =~ ^([0-9a-f]{64})[[:space:]][[:space:]](.+)$ ]] || fail 'Malformed SHA256SUMS entry'
  digest=${BASH_REMATCH[1]}
  path=${BASH_REMATCH[2]#./}
  [[ -n ${expected[$path]+yes} ]] || fail "Unexpected checksummed path: $path"
  [[ -z ${seen[$path]+yes} ]] || fail "Duplicate checksummed path: $path"
  seen["$path"]=1
  local_file=$(local_path "$path")
  actual=$(sha256sum -- "$local_file") || fail "Cannot read: $local_file"
  [[ ${actual%% *} == "$digest" ]] || fail "A release checksum does not match: $local_file"
  ((count+=1))
done < "$sums"
[[ $count -eq ${#artifacts[@]} ]] || fail "SHA256SUMS lists $count artifacts, expected ${#artifacts[@]}"
for path in "${artifacts[@]}"; do
  [[ -n ${seen[$path]+yes} ]] || fail "Artifact is not included in SHA256SUMS: $path"
done

metadata_field() {
  local pattern=$1
  grep -Eq "$pattern" "$metadata" || fail "Missing or invalid release metadata: $pattern"
}
metadata_field '^release=v[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9][A-Za-z0-9.-]*)?$'
metadata_field '^format=continuumx-playground-runtime-v1$'
metadata_field "^binary_target=linux/$arch\$"
metadata_field '^mapper_protocol=virtual-ethernet$'
metadata_field '^firmware_versions=sim-1\.0\.0,sim-1\.1\.0$'
metadata_field '^candidate_type=local-demo-binaries$'
metadata_field '^source_worktree=clean$'
metadata_field '^source_disclosure=no-source-or-sdk-in-runtime-archive$'
metadata_field '^source_git_commit=[0-9a-f]{40,64}$'
metadata_field '^sdk_api_git_commit=[0-9a-f]{40,64}$'
metadata_field '^sdk_mapper_framework_git_commit=[0-9a-f]{40,64}$'

# Validate reference Device identities as well as hashes; models must remain shared.
case "$arch" in
  amd64) node=u2deb-edge; suffix=001 ;;
  arm64) node=u2deb-edge-mp25-0; suffix=arm64-001 ;;
esac
for ecu in thermal tire-pressure; do
  base="manifests/samples/devices/$ecu-device-instance.yaml"
  instance=$(local_path "$base")
  device="automotive-$ecu-ecu-fw-$suffix"
  grep -Fxq "  name: $device" "$instance" || fail "Wrong Device name: $instance"
  grep -Fxq "  nodeName: $node" "$instance" || fail "Wrong Device node: $instance"
  grep -Fxq "      endpoint: virtual-ethernet://$device" "$instance" || fail "Wrong Device endpoint: $instance"
  if [[ "$arch" == arm64 ]]; then
    model="manifests/samples/devices/$ecu-device-model.yaml"
    cmp -s "$model" "$(local_path "$model")" || fail "ARM64 DeviceModel differs from shared AMD64 model: $model"
  fi
done

check_elf() {
  local path=$1 description
  [[ -x "$path" ]] || fail "Not executable: $path"
  description=$(LC_ALL=C file -Lb "$path")
  [[ $description == *'ELF 64-bit'* ]] || fail "Not a Linux/${arch^^} ELF executable: $path ($description)"
  case "$arch" in
    amd64) [[ $description == *'x86-64'* || $description == *'x86_64'* ]] || fail "Not a Linux/AMD64 ELF executable: $path ($description)" ;;
    arm64) [[ $description == *'aarch64'* || $description == *'ARM aarch64'* ]] || fail "Not a Linux/ARM64 ELF executable: $path ($description)" ;;
  esac
}
# Run firmware identity checks natively when possible, otherwise use user-mode QEMU.
runner=()
case "$(uname -m):$arch" in
  x86_64:amd64|aarch64:arm64) ;;
  *)
    case "$arch" in amd64) emulator=qemu-x86_64 ;; arm64) emulator=qemu-aarch64 ;; esac
    if command -v "${emulator}-static" >/dev/null 2>&1; then runner=("${emulator}-static")
    elif command -v "$emulator" >/dev/null 2>&1; then runner=("$emulator")
    else fail "Install $emulator user-mode emulation to verify $arch firmware on this host"; fi ;;
esac
check_elf "bin/mapper/linux-$arch/virtual-ethernet-mapper"
for ecu in virtual-thermal-ecu virtual-tire-pressure-ecu; do
  for version in sim-1.0.0 sim-1.1.0; do
    path="bin/ecu/linux-$arch/$ecu-$version"
    check_elf "$path"
    actual=$("${runner[@]}" "$path" -version) || fail "Failed to run firmware identity check: $path"
    [[ "$actual" == "$version" ]] || fail "Firmware identity mismatch: $path reports '$actual', expected '$version'"
  done
done
for helper in deploy/libexec/activate-virtual-thermal-ecu deploy/libexec/activate-virtual-tire-ecu; do
  [[ -x "$helper" ]] || fail "Not executable: $helper"
done

printf 'Multi-ECU runtime verified: %d artifacts, 5 Linux/%s binaries, 2 activation helpers.\n' "$count" "${arch^^}"
printf 'Checksums and release metadata verified. No files were modified.\n'
