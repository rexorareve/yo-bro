#!/usr/bin/env bash
# Long-running retry loop — ek job ke andar ghanton tak
set -uo pipefail
NAME="${NAME:-rexorareve-oci}"
AD="${AD:-vTIl:AP-HYDERABAD-1-AD-1}"
MAX_MIN="${MAX_MINUTES:-340}"
INTERVAL="${INTERVAL:-180}"
BOOT_GB="${BOOT_GB:-200}"
START=$(date +%s); DEADLINE=$(( START + MAX_MIN*60 )); n=0; backoff=0

# ---- guard: koi bhi A1 instance pehle se hai? (duplicate = billing risk) ----
any_a1() {
  python3 - <<'PY'
import os, sys
import oci
try:
    cfg = oci.config.from_file(os.path.expanduser("~/.oci/config"))
    c = oci.core.ComputeClient(cfg)
    inst = c.list_instances(compartment_id=cfg["tenancy"]).data
    alive = [i for i in inst if i.shape.startswith("VM.Standard.A1")
             and i.lifecycle_state not in ("TERMINATED","TERMINATING")]
    for i in alive:
        print(f"{i.display_name}|{i.id}|{i.lifecycle_state}")
    sys.exit(0 if alive else 1)
except Exception as e:
    sys.stderr.write(f"guard_error: {e}\n")
    sys.exit(2)
PY
}

echo "=== SEGMENT START $(date -u +%H:%M:%SZ) | max ${MAX_MIN}m | interval ${INTERVAL}s | boot ${BOOT_GB}GB ==="

while [ "$(date +%s)" -lt "$DEADLINE" ]; do
  if EXIST=$(any_a1); then
    echo "=== ALREADY EXISTS: $EXIST — exit $(date -u +%H:%M:%SZ) ==="
    exit 0
  fi
  n=$((n+1))
  OUT=$(oci compute instance launch \
    --compartment-id "$COMPARTMENT" --availability-domain "$AD" \
    --shape VM.Standard.A1.Flex --shape-config '{"ocpus":2,"memoryInGBs":12}' \
    --image-id "$IMAGE_ID" --subnet-id "$SUBNET_ID" \
    --assign-public-ip true --display-name "$NAME" \
    --boot-volume-size-in-gbs "$BOOT_GB" \
    --metadata "{\"ssh_authorized_keys\":\"$SSH_PUB\"}" --output json 2>&1)
  if echo "$OUT" | grep -q '"id"'; then
    echo "=== SUCCESS attempt $n $(date -u +%H:%M:%SZ) ==="; echo "$OUT" | head -40; exit 0
  elif echo "$OUT" | grep -qi "capacity"; then
    echo "try $n $(date -u +%H:%M:%SZ): OUT_OF_CAPACITY"; backoff=0
  elif echo "$OUT" | grep -qi "TooManyRequests\|too many"; then
    backoff=$(( backoff + 180 )); [ $backoff -gt 900 ] && backoff=900
    echo "try $n $(date -u +%H:%M:%SZ): RATE_LIMITED (backoff ${backoff}s)"
  else
    echo "try $n $(date -u +%H:%M:%SZ): OTHER"; echo "$OUT" | head -10; backoff=0
  fi
  sleep $(( INTERVAL + backoff ))
done
echo "=== SEGMENT END $(date -u +%H:%M:%SZ) after $n attempts — next segment continues ==="
exit 0
