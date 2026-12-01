#!/bin/sh
# Wait for the cloud node to publish a kubeconfig, then serve I-4.
set -eu

KUBECONFIG="${KUBECONFIG:-/var/cx-join/kubeconfig}"
READY_FILE="${CLOUD_READY_FILE:-/var/cx-join/cloud-ready}"
MAX_WAIT="${DTPUBLISHER_WAIT_SECS:-600}"

wait_for() {
  path="$1"
  label="$2"
  elapsed=0
  echo "dtpublisher: waiting for ${label} (${path})"
  while [ ! -e "$path" ] || [ ! -s "$path" ]; do
    if [ "$elapsed" -ge "$MAX_WAIT" ]; then
      echo "dtpublisher: timeout waiting for ${label}" >&2
      exit 1
    fi
    sleep 2
    elapsed=$((elapsed + 2))
  done
}

wait_for "$KUBECONFIG" "kubeconfig"
# cloud-ready is an empty touch file; -s would never pass.
elapsed=0
echo "dtpublisher: waiting for cloud-ready (${READY_FILE})"
while [ ! -f "$READY_FILE" ]; do
  if [ "$elapsed" -ge "$MAX_WAIT" ]; then
    echo "dtpublisher: timeout waiting for cloud-ready" >&2
    exit 1
  fi
  sleep 2
  elapsed=$((elapsed + 2))
done

echo "dtpublisher: starting serve (insecure-dev playground mode)"
exec dtpublisher serve \
  --config /etc/dtpublisher/config.yaml \
  --kubeconfig "$KUBECONFIG" \
  --insecure-dev \
  --enable-query \
  "$@"
