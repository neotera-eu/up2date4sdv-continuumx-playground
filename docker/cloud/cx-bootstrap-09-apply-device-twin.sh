#!/bin/bash
# Apply automotive DeviceModel + Device once the edge node is Ready.
#
# Manifests live at /opt/cx/devices/ (copied from manifests/samples/devices).
# After apply, signal the edge (shared cx-join volume) so it can restart the
# mapper once Devices exist — otherwise DMI may have registered with no twins.

THERMAL=automotive-thermal-ecu-fw-001
TIRE=automotive-tire-pressure-ecu-fw-001

echo "waiting for edge node u2deb-edge"
for _ in $(seq 1 120); do
  if kubectl get node u2deb-edge >/dev/null 2>&1; then
    ready=$(kubectl get node u2deb-edge \
      -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)
    [[ "$ready" == True ]] && break
  fi
  sleep 2
done

ready=$(kubectl get node u2deb-edge \
  -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null || true)
if [[ "$ready" != True ]]; then
  echo "error: edge node u2deb-edge not Ready"
  kubectl get nodes -o wide || true
  exit 1
fi

echo "applying thermal + tire-pressure device models and devices"
kubectl apply -f /opt/cx/devices/thermal-device-model.yaml
kubectl apply -f /opt/cx/devices/tire-pressure-device-model.yaml
kubectl apply -f /opt/cx/devices/thermal-device-instance.yaml
kubectl apply -f /opt/cx/devices/tire-pressure-device-instance.yaml

# Edge watches this file and restarts the mapper once (see edge bootstrap 06).
mkdir -p /var/cx-join
date -u +%Y-%m-%dT%H:%M:%SZ > /var/cx-join/devices-applied
chmod 644 /var/cx-join/devices-applied
echo "signaled edge via /var/cx-join/devices-applied"

echo "waiting for DeviceStatus twins on ${THERMAL} and ${TIRE}"
ok=0
for _ in $(seq 1 120); do
  thermal=$(kubectl get devicestatus "$THERMAL" -n default \
    -o jsonpath='{.status.twins[*].propertyName}' 2>/dev/null || true)
  tire=$(kubectl get devicestatus "$TIRE" -n default \
    -o jsonpath='{.status.twins[*].propertyName}' 2>/dev/null || true)
  if echo "$thermal" | grep -q 'coolantTemperature' \
     && echo "$thermal" | grep -q 'firmwareVersion' \
     && echo "$tire" | grep -q 'frontLeftPressure' \
     && echo "$tire" | grep -q 'firmwareVersion'; then
    ok=1
    break
  fi
  sleep 2
done

kubectl get devicemodel,device,devicestatus -n default || true

if [[ -f /opt/cx/nginx-edge.yaml ]]; then
  echo "applying nginx edge workload"
  kubectl apply -f /opt/cx/nginx-edge.yaml || echo "warning: nginx apply failed"
fi

if [[ "$ok" != 1 ]]; then
  echo "error: DeviceStatus twins not ready for ${THERMAL} / ${TIRE}"
  exit 1
fi

echo "device twin resources ready"
