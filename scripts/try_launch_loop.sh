#!/usr/bin/env bash
set -uo pipefail
NAME="${NAME:-rexorareve-oci}"
AD="${AD:-vTIl:AP-HYDERABAD-1-AD-1}"
MAX_MIN="${MAX_MINUTES:-340}"
INTERVAL="${INTERVAL:-180}"
BOOT_GB="${BOOT_GB:-200}"
ATTEMPT_LOG="/tmp/attempts.log"; touch "$ATTEMPT_LOG"
START=$(date +%s); DEADLINE=$(( START + MAX_MIN*60 )); n=0; backoff=0; ok=0

any_a1() {
  python3 - <<'PY'
import os, sys, oci
try:
    cfg = oci.config.from_file(os.path.expanduser("~/.oci/config"))
    inst = oci.core.ComputeClient(cfg).list_instances(compartment_id=cfg["tenancy"]).data
    alive = [i for i in inst if i.shape.startswith("VM.Standard.A1")
             and i.lifecycle_state not in ("TERMINATED","TERMINATING")]
    for i in alive: print(f"{i.display_name}|{i.id}|{i.lifecycle_state}")
    sys.exit(0 if alive else 1)
except Exception as e:
    sys.stderr.write(f"guard_error: {e}\n"); sys.exit(2)
PY
}

push_status() {
  [ -z "${STATUS_TOKEN:-}" ] && return 0
  local body summary
  summary=$(tail -12 "$ATTEMPT_LOG")
  body=$(printf '%s\n' \
    "# Oracle VM Launch — Live Status" "" \
    "Updated: $(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    "Segment: $SEGMENT · Attempts this segment: $n · Success: $ok" "" \
    '```' "$summary" '```' | base64 -w0)
  local sha
  sha=$(curl -s -H "Authorization: Bearer $STATUS_TOKEN" \
    "https://api.github.com/repos/${GITHUB_REPOSITORY}/contents/STATUS.md" \
    | python3 -c "import sys,json;d=json.load(sys.stdin);print(d.get('sha',''))" 2>/dev/null)
  local payload
  if [ -n "$sha" ]; then
    payload=$(printf '{"message":"status: attempt %s","content":"%s","branch":"main","sha":"%s"}' "$n" "$body" "$sha")
  else
    payload=$(printf '{"message":"status: attempt %s","content":"%s","branch":"main"}' "$n" "$body")
  fi
  curl -s -o /dev/null -X PUT -H "Authorization: Bearer $STATUS_TOKEN" \
    -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/${GITHUB_REPOSITORY}/contents/STATUS.md" -d "$payload" || true
}

echo "=== SEGMENT ${SEGMENT:-?} START $(date -u +%H:%M:%SZ) | ${MAX_MIN}m | ${INTERVAL}s | ${BOOT_GB}GB ===" | tee -a "$ATTEMPT_LOG"

while [ "$(date +%s)" -lt "$DEADLINE" ]; do
  if EXIST=$(any_a1); then
    echo "ALREADY EXISTS: $EXIST" | tee -a "$ATTEMPT_LOG"; push_status; exit 0
  fi
  n=$((n+1)); TS=$(date -u +%H:%M:%SZ)
  OUT=$(oci compute instance launch \
    --compartment-id "$COMPARTMENT" --availability-domain "$AD" \
    --shape VM.Standard.A1.Flex --shape-config '{"ocpus":2,"memoryInGBs":12}' \
    --image-id "$IMAGE_ID" --subnet-id "$SUBNET_ID" \
    --assign-public-ip true --display-name "$NAME" \
    --boot-volume-size-in-gbs "$BOOT_GB" \
    --metadata "{\"ssh_authorized_keys\":\"$SSH_PUB\"}" --output json 2>&1)
  if echo "$OUT" | grep -q '"id"'; then
    ok=$((ok+1)); echo "$TS SUCCESS attempt $n" | tee -a "$ATTEMPT_LOG"; push_status; exit 0
  elif echo "$OUT" | grep -qi "capacity"; then
    echo "$TS try $n OUT_OF_CAPACITY" | tee -a "$ATTEMPT_LOG"; backoff=0
  elif echo "$OUT" | grep -qi "TooManyRequests\|too many"; then
    backoff=$(( backoff + 180 )); [ $backoff -gt 900 ] && backoff=900
    echo "$TS try $n RATE_LIMITED backoff=${backoff}s" | tee -a "$ATTEMPT_LOG"
  else
    echo "$TS try $n OTHER" | tee -a "$ATTEMPT_LOG"; echo "$OUT" | head -6 | tee -a "$ATTEMPT_LOG"; backoff=0
  fi
  [ $(( n % 5 )) -eq 0 ] && push_status
  sleep $(( INTERVAL + backoff ))
done
echo "=== SEGMENT ${SEGMENT:-?} END $(date -u +%H:%M:%SZ) attempts=$n ===" | tee -a "$ATTEMPT_LOG"
push_status
exit 0
