#!/bin/sh
# Seed Virtual ECU firmware binaries into the catalog volume, then start Next.js.
# Packages are arch-qualified: <ecu>-amd64 / <ecu>-arm64.
set -eu

DATA_DIR="${FIRMWARE_DATA_DIR:-/data/firmwares}"
SEED_DIR="${FIRMWARE_SEED_DIR:-/opt/firmware-seed}"
META="${DATA_DIR}/meta.json"
FILES="${DATA_DIR}/files"

mkdir -p "$FILES"

# Drop legacy unsuffixed playground names so only arch-qualified packages remain.
if [ -f "$META" ]; then
  node - "$META" <<'NODE'
const fs = require("fs");
const metaPath = process.argv[2];
let items = [];
try {
  const parsed = JSON.parse(fs.readFileSync(metaPath, "utf8"));
  if (Array.isArray(parsed.items)) items = parsed.items;
} catch {}
const legacy = new Set(["virtual-thermal-ecu", "virtual-tire-pressure-ecu"]);
const kept = items.filter((x) => !legacy.has(x.name));
if (kept.length !== items.length) {
  fs.writeFileSync(metaPath, JSON.stringify({ items: kept }, null, 2));
  console.log(`pruned ${items.length - kept.length} legacy unsuffixed firmware entries`);
}
NODE
fi

seed_one() {
  name="$1"
  version="$2"
  src="$3"
  desc="$4"
  model="$5"

  if [ ! -f "$src" ]; then
    echo "seed skip ${name}@${version}: missing ${src}"
    return 0
  fi

  stored="$(printf '%s__%s.bin' "$name" "$version")"
  dest="${FILES}/${stored}"
  cp -f "$src" "$dest"
  size="$(wc -c <"$dest" | tr -d ' ')"
  sha="$(sha256sum "$dest" | awk '{print $1}')"
  id="$(cat /proc/sys/kernel/random/uuid 2>/dev/null || echo "${name}-${version}")"
  uploaded="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

  node - "$META" "$name" "$version" "$desc" "$stored" "$size" "$sha" "$id" "$uploaded" "$src" "$model" <<'NODE'
const fs = require("fs");
const path = require("path");
const [metaPath, name, version, description, storedAs, size, sha256, id, uploadedAt, src, deviceModel] = process.argv.slice(2);
let items = [];
try {
  const parsed = JSON.parse(fs.readFileSync(metaPath, "utf8"));
  if (Array.isArray(parsed.items)) items = parsed.items;
} catch {}
items = items.filter((x) => !(x.name === name && x.version === version));
items.push({
  id,
  name,
  version,
  description,
  deviceModel,
  originalName: path.basename(src),
  storedAs,
  size: Number(size),
  sha256,
  uploadedAt,
});
fs.writeFileSync(metaPath, JSON.stringify({ items }, null, 2));
console.log(`seeded ${name}@${version} model=${deviceModel} (${size} bytes)`);
NODE
}

# Official playground binaries from bin/ecu/linux-{amd64,arm64}/.
for arch in amd64 arm64; do
  seed_one "virtual-thermal-ecu-${arch}" sim-1.0.0 \
    "${SEED_DIR}/${arch}/virtual-thermal-ecu-sim-1.0.0" \
    "Initial Virtual Thermal ECU ${arch} (bin/ecu …-sim-1.0.0) — edge boot baseline" \
    automotive-thermal-ecu-fw-demo

  seed_one "virtual-thermal-ecu-${arch}" sim-1.1.0 \
    "${SEED_DIR}/${arch}/virtual-thermal-ecu-sim-1.1.0" \
    "Update candidate Virtual Thermal ECU ${arch} (bin/ecu …-sim-1.1.0) — twin OTA target" \
    automotive-thermal-ecu-fw-demo

  seed_one "virtual-tire-pressure-ecu-${arch}" sim-1.0.0 \
    "${SEED_DIR}/${arch}/virtual-tire-pressure-ecu-sim-1.0.0" \
    "Initial Virtual Tire-Pressure ECU ${arch} (bin/ecu …-sim-1.0.0) — edge boot baseline" \
    automotive-tire-pressure-ecu-fw-demo

  seed_one "virtual-tire-pressure-ecu-${arch}" sim-1.1.0 \
    "${SEED_DIR}/${arch}/virtual-tire-pressure-ecu-sim-1.1.0" \
    "Update candidate Virtual Tire-Pressure ECU ${arch} (bin/ecu …-sim-1.1.0) — twin OTA target" \
    automotive-tire-pressure-ecu-fw-demo
done

exec node server.js
