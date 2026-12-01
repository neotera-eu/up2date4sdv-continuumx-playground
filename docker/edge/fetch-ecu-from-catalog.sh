#!/usr/bin/env bash
# Download one Virtual ECU binary from firmware-catalog and stage it.
# Catalog is the only firmware source. Nothing is baked into the edge image.
#
# Usage: fetch-ecu-from-catalog.sh <catalog-base-name> <version> [--install-active]
#
# catalog-base-name (arch suffix is added automatically):
#   virtual-thermal-ecu
#   virtual-tire-pressure-ecu
#
# Catalog package names are <base>-amd64 or <base>-arm64.
# Staged candidate path stays <base>-<version> for the local activators.
#
# Env:
#   FIRMWARE_CATALOG_URL   default http://firmware-catalog:3100
#   FIRMWARE_ARCH          amd64|arm64 (default: detect from uname -m)
#   FIRMWARE_FETCH_TIMEOUT default 30
#   FIRMWARE_FETCH_RETRIES default 60

set -euo pipefail

NAME=${1:-}
VERSION=${2:-}
INSTALL_ACTIVE=0
[[ "${3:-}" == "--install-active" ]] && INSTALL_ACTIVE=1

case "$VERSION" in
  sim-1.0.0|sim-1.1.0) ;;
  *) echo "Unsupported firmware version: $VERSION" >&2; exit 2 ;;
esac

# Accept either base name or already-qualified <base>-amd64|arm64.
BASE_NAME="$NAME"
case "$NAME" in
  *-amd64) BASE_NAME="${NAME%-amd64}" ;;
  *-arm64) BASE_NAME="${NAME%-arm64}" ;;
esac

case "$BASE_NAME" in
  virtual-thermal-ecu)
    ACTIVE=/opt/continuumx/virtual-thermal-ecu/virtual-thermal-ecu
    ;;
  virtual-tire-pressure-ecu)
    ACTIVE=/opt/continuumx/virtual-tire-pressure-ecu/virtual-tire-pressure-ecu
    ;;
  *)
    echo "Unsupported firmware name: $NAME" >&2
    exit 2
    ;;
esac
[[ $(id -u) == 0 ]] || { echo 'Must run as root' >&2; exit 1; }

if [[ -f /etc/continuumx/firmware-catalog.env ]]; then
  # shellcheck disable=SC1091
  set -a
  source /etc/continuumx/firmware-catalog.env
  set +a
fi

detect_arch() {
  case "${FIRMWARE_ARCH:-$(uname -m)}" in
    x86_64|amd64) printf '%s\n' amd64 ;;
    aarch64|arm64) printf '%s\n' arm64 ;;
    *)
      echo "Unsupported firmware arch: ${FIRMWARE_ARCH:-$(uname -m)}" >&2
      exit 1
      ;;
  esac
}

ARCH="$(detect_arch)"
case "$NAME" in
  *-amd64) CATALOG_NAME="$NAME"; ARCH=amd64 ;;
  *-arm64) CATALOG_NAME="$NAME"; ARCH=arm64 ;;
  *) CATALOG_NAME="${BASE_NAME}-${ARCH}" ;;
esac

CANDIDATES=/opt/continuumx/firmware-candidates
CATALOG_URL="${FIRMWARE_CATALOG_URL:-http://firmware-catalog:3100}"
TIMEOUT="${FIRMWARE_FETCH_TIMEOUT:-30}"
RETRIES="${FIRMWARE_FETCH_RETRIES:-60}"
# Local activators expect <base>-<version> (no arch in the filename).
SOURCE="${CANDIDATES}/${BASE_NAME}-${VERSION}"
BASE="${CATALOG_URL%/}"
URL="${BASE}/api/download?name=${CATALOG_NAME}&version=${VERSION}"

mkdir -p "$CANDIDATES" "$(dirname "$ACTIVE")" /var/log

echo "waiting for firmware-catalog at ${BASE}/api/health"
ok=0
for _ in $(seq 1 "$RETRIES"); do
  if curl -fsS --max-time 3 "${BASE}/api/health" >/dev/null 2>&1; then
    ok=1
    break
  fi
  sleep 1
done
[[ "$ok" == 1 ]] || {
  echo "error: firmware-catalog unreachable at ${BASE}" >&2
  exit 1
}

echo "fetching firmware ${CATALOG_NAME}@${VERSION} (arch=${ARCH}) from ${URL}"
tmp="$(mktemp "${CANDIDATES}/.download.XXXXXX")"
hdr="$(mktemp "${CANDIDATES}/.headers.XXXXXX")"
if ! curl -fsSL --max-time "$TIMEOUT" -D "$hdr" -o "$tmp" "$URL"; then
  rm -f "$tmp" "$hdr"
  echo "error: catalog download failed for ${CATALOG_NAME}@${VERSION}" >&2
  exit 1
fi

chmod 0755 "$tmp"
chown root:root "$tmp"
chmod go-w "$tmp"

embedded="$(/usr/bin/env "$tmp" -version 2>/dev/null || true)"
if [[ "$embedded" != "$VERSION" ]]; then
  rm -f "$tmp" "$hdr"
  echo "error: downloaded binary reports '${embedded}', expected '${VERSION}'" >&2
  exit 1
fi

file_sha="$(sha256sum "$tmp" | awk '{print $1}')"
# Catalog publishes the digest on the download response and in /api/firmwares.
hdr_sha="$(awk 'BEGIN{IGNORECASE=1} tolower($1)=="x-firmware-sha256:"{gsub(/\r/,"",$2); print $2; exit}' "$hdr")"
meta_sha=""
if meta_json="$(curl -fsS --max-time 5 "${BASE}/api/firmwares" 2>/dev/null)"; then
  meta_sha="$(printf '%s' "$meta_json" | tr -d ' \n\t' | tr '{' '\n' \
    | grep -F "\"name\":\"${CATALOG_NAME}\"" \
    | grep -F "\"version\":\"${VERSION}\"" \
    | head -n1 \
    | sed -n 's/.*"sha256":"\([a-fA-F0-9]\{64\}\)".*/\1/p')"
fi
expected_sha="${hdr_sha:-$meta_sha}"
if [[ -z "$expected_sha" ]]; then
  rm -f "$tmp" "$hdr"
  echo "error: catalog did not publish sha256 for ${CATALOG_NAME}@${VERSION}" >&2
  exit 1
fi
if [[ -n "$hdr_sha" && -n "$meta_sha" && "$hdr_sha" != "$meta_sha" ]]; then
  rm -f "$tmp" "$hdr"
  echo "error: catalog header/list sha disagree for ${CATALOG_NAME}@${VERSION}" >&2
  exit 1
fi
if [[ "$file_sha" != "$expected_sha" ]]; then
  rm -f "$tmp" "$hdr"
  echo "error: sha256 mismatch for ${CATALOG_NAME}@${VERSION} file=${file_sha} catalog=${expected_sha}" >&2
  exit 1
fi
rm -f "$hdr"

mv -f "$tmp" "$SOURCE"
echo "staged candidate ${SOURCE} sha256=${file_sha}"
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) fetched ${CATALOG_NAME}@${VERSION} from ${URL} sha256=${file_sha}" \
  >>/var/log/continuumx-catalog-fetch.log

if [[ "$INSTALL_ACTIVE" == 1 ]]; then
  if [[ -x "$ACTIVE" ]]; then
    echo "active ECU already present at ${ACTIVE}; leaving in place"
  else
    install -o root -g root -m 0755 "$SOURCE" "$ACTIVE"
    echo "installed active ECU ${ACTIVE} (${VERSION})"
  fi
fi
