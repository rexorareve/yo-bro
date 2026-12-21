#!/usr/bin/env bash
# Long-running loop: ek hi job ke andar ghanton tak retry karta hai
# GitHub cron throttled hai, isliye job ke andar loop chalana zyada reliable hai
set -uo pipefail

NAME="${NAME:-rexorareve-oci}"
AD="${AD:-vTIl:AP-HYDERABAD-1-AD-1}"
MAX_MIN="${MAX_MINUTES:-340}"      # 5h40m (job limit 6h)
INTERVAL="${INTERVAL:-180}"        # 3 min between attempts
BOOT_GB="${BOOT_GB:-200}"

START=$(date +%s)
DEADLINE=$(( START + MAX_MIN*60 ))
n=0
backoff=0

echo "=== LOOP START $(date -u +%H:%M:%SZ) | max ${MAX_MIN}m | interval ${INTERVAL}s | ${BOOT_GB}GB boot ==="

while [ "$(date +%s)" -lt "$DEADLINE" ]; do

  # 1) already exists? (idempotent — duplicate kabhi nahi)
  EXIST=$(oci search resource structured-search \
    --query-text "query instance resources where displayName = '$NAME'" \
    --limit 3 --output json 2>/dev/null \
    | python3 -c "import sys,json;d=json.load(sys.stdin).get('data',{}).get('items',[]);print(d[0]['identifier'] if d else '')" 2>/dev/null)

  if [ -n "$EXIST" ]; then
    echo "=== ALREADY EXISTS: $EXIST — loop exit $(date -u +%H:%M:%SZ) ==="
    exit 0
  fi

  n=$((n+1))

  # 2) attempt launch
  OUT=$(oci compute instance launch \
    --compartment-id "$COMPARTMENT" \
    --availability-domain "$AD" \
    --shape VM.Standard.A1.Flex \
    --shape-config '{"ocpus":2,"memoryInGBs":12}' \
    --image-id "$IMAGE_ID" \
    --subnet-id "$SUBNET_ID" \
    --assign-public-ip true \
    --display-name "$NAME" \
    --boot-volume-size-in-gbs "$BOOT_GB" \
    --metadata "{\"ssh_authorized_keys\":\"$SSH_PUB\"}" \
    --output json 2>&1)

  if echo "$OUT" | grep -q '"id"'; then
    echo "=== SUCCESS attempt $n $(date -u +%H:%M:%SZ) ==="
    echo "$OUT" | head -40
    exit 0
  elif echo "$OUT" | grep -qi "capacity"; then
    echo "try $n $(date -u +%H:%M:%SZ): OUT_OF_CAPACITY"
    backoff=0
  elif echo "$OUT" | grep -qi "TooManyRequests\|too many"; then
    backoff=$(( backoff + 180 )); [ $backoff -gt 900 ] && backoff=900
    echo "try $n $(date -u +%H:%M:%SZ): RATE_LIMITED (backoff ${backoff}s)"
  else
    echo "try $n $(date -u +%H:%M:%SZ): OTHER"
    echo "$OUT" | head -12
    backoff=0
  fi

  sleep $(( INTERVAL + backoff ))
done

echo "=== LOOP END $(date -u +%H:%M:%SZ) after $n attempts (next run will continue) ==="
exit 0
