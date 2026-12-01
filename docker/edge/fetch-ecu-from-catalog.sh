#!/usr/bin/env bash
# Download one Virtual ECU binary from firmware-catalog and stage it.
# Catalog is the only firmware source. Nothing is baked into the edge image.
#
# Usage: fetch-ecu-from-catalog.sh <catalog-name> <version> [--install-active]
#
# catalog-name:
#   virtual-thermal-ecu
#   virtual-tire-pressure-ecu
#
# Env:
#   FIRMWARE_CATALOG_URL   default http://firmware-catalog:3100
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
case "$NAME" in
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

CANDIDATES=/opt/continuumx/firmware-candidates
CATALOG_URL="${FIRMWARE_CATALOG_URL:-http://firmware-catalog:3100}"
TIMEOUT="${FIRMWARE_FETCH_TIMEOUT:-30}"
RETRIES="${FIRMWARE_FETCH_RETRIES:-60}"
SOURCE="${CANDIDATES}/${NAME}-${VERSION}"
BASE="${CATALOG_URL%/}"
URL="${BASE}/api/download?name=${NAME}&version=${VERSION}"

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

echo "fetching firmware ${NAME}@${VERSION} from ${URL}"
tmp="$(mktemp "${CANDIDATES}/.download.XXXXXX")"
hdr="$(mktemp "${CANDIDATES}/.headers.XXXXXX")"
if ! curl -fsSL --max-time "$TIMEOUT" -D "$hdr" -o "$tmp" "$URL"; then
  rm -f "$tmp" "$hdr"
  echo "error: catalog download failed for ${NAME}@${VERSION}" >&2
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
    | grep -F "\"name\":\"${NAME}\"" \
    | grep -F "\"version\":\"${VERSION}\"" \
    | head -n1 \
    | sed -n 's/.*"sha256":"\([a-fA-F0-9]\{64\}\)".*/\1/p')"
fi
expected_sha="${hdr_sha:-$meta_sha}"
if [[ -z "$expected_sha" ]]; then
  rm -f "$tmp" "$hdr"
  echo "error: catalog did not publish sha256 for ${NAME}@${VERSION}" >&2
  exit 1
fi
if [[ -n "$hdr_sha" && -n "$meta_sha" && "$hdr_sha" != "$meta_sha" ]]; then
  rm -f "$tmp" "$hdr"
  echo "error: catalog header/list sha disagree for ${NAME}@${VERSION}" >&2
  exit 1
fi
if [[ "$file_sha" != "$expected_sha" ]]; then
  rm -f "$tmp" "$hdr"
  echo "error: sha256 mismatch for ${NAME}@${VERSION} file=${file_sha} catalog=${expected_sha}" >&2
  exit 1
fi
rm -f "$hdr"

mv -f "$tmp" "$SOURCE"
echo "staged candidate ${SOURCE} sha256=${file_sha}"
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) fetched ${NAME}@${VERSION} from ${URL} sha256=${file_sha}" \
  >>/var/log/continuumx-catalog-fetch.log

if [[ "$INSTALL_ACTIVE" == 1 ]]; then
  if [[ -x "$ACTIVE" ]]; then
    echo "active ECU already present at ${ACTIVE}; leaving in place"
  else
    install -o root -g root -m 0755 "$SOURCE" "$ACTIVE"
    echo "installed active ECU ${ACTIVE} (${VERSION})"
  fi
fi
