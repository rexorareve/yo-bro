#!/usr/bin/env bash
set -uo pipefail
NAME="${NAME:-rexorareve-oci}"
AD="${AD:-vTIl:AP-HYDERABAD-1-AD-1}"
MAX_MIN="${MAX_MINUTES:-340}"
INTERVAL="${INTERVAL:-120}"          # normal mode: 2 min
BURST_INTERVAL="${BURST_INTERVAL:-60}"  # off-peak: 1 min
BOOT_GB="${BOOT_GB:-200}"
FDS=("FAULT-DOMAIN-1" "FAULT-DOMAIN-2" "FAULT-DOMAIN-3")
ATTEMPT_LOG="/tmp/attempts.log"; touch "$ATTEMPT_LOG"
START=$(date +%s); DEADLINE=$(( START + MAX_MIN*60 )); n=0; backoff=0; ok=0

# ---- off-peak window: 20:30–01:00 UTC  =  02:00–06:30 IST ----
in_burst() {
  local t=$(( 10#$(date -u +%H) * 60 + 10#$(date -u +%M) ))
  [ "$t" -ge 1230 ] || [ "$t" -le 60 ]   # >=20:30 UTC  OR  <=01:00 UTC
}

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
  local mode="$1" body summary
  summary=$(tail -12 "$ATTEMPT_LOG")
  body=$(printf '%s\n' \
    "# Oracle VM Launch — Live Status" "" \
    "Updated: $(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    "Segment: $SEGMENT · Attempts: $n · Mode: **$mode** · Success: $ok" \
    "Fault domains: FD-1 / FD-2 / FD-3 rotated · Size: 2 OCPU / 12 GB · Boot: ${BOOT_GB} GB" \
    "Off-peak burst: 02:00–06:30 IST (20:30–01:00 UTC)" "" \
    '```' "$summary" '```' | base64 -w0)
  local sha
  sha=$(curl -s -H "Authorization: Bearer $STATUS_TOKEN" \
    "https://api.github.com/repos/${GITHUB_REPOSITORY}/contents/STATUS.md" \
    | python3 -c "import sys,json;print(json.load(sys.stdin).get('sha',''))" 2>/dev/null)
  if [ -n "$sha" ]; then
    curl -s -o /dev/null -X PUT -H "Authorization: Bearer $STATUS_TOKEN" -H "Accept: application/vnd.github+json" \
      "https://api.github.com/repos/${GITHUB_REPOSITORY}/contents/STATUS.md" \
      -d "$(printf '{"message":"status: attempt %s (%s)","content":"%s","branch":"main","sha":"%s"}' "$n" "$mode" "$body" "$sha")" || true
  else
    curl -s -o /dev/null -X PUT -H "Authorization: Bearer $STATUS_TOKEN" -H "Accept: application/vnd.github+json" \
      "https://api.github.com/repos/${GITHUB_REPOSITORY}/contents/STATUS.md" \
      -d "$(printf '{"message":"status: attempt %s (%s)","content":"%s","branch":"main"}' "$n" "$mode" "$body")" || true
  fi
}

echo "=== SEGMENT ${SEGMENT:-?} START $(date -u +%H:%M:%SZ) | ${MAX_MIN}m | normal=${INTERVAL}s burst=${BURST_INTERVAL}s | FD rotation | ${BOOT_GB}GB ===" | tee -a "$ATTEMPT_LOG"

while [ "$(date +%s)" -lt "$DEADLINE" ]; do
  for FD in "${FDS[@]}"; do
    [ "$(date +%s)" -lt "$DEADLINE" ] || break

    if EXIST=$(any_a1); then
      echo "ALREADY EXISTS: $EXIST" | tee -a "$ATTEMPT_LOG"; push_status "done"; exit 0
    fi
    if in_burst; then MODE="burst"; INT="$BURST_INTERVAL"; else MODE="normal"; INT="$INTERVAL"; fi

    n=$((n+1)); TS=$(date -u +%H:%M:%SZ)
    OUT=$(oci compute instance launch \
      --compartment-id "$COMPARTMENT" --availability-domain "$AD" \
      --fault-domain "$FD" \
      --shape VM.Standard.A1.Flex --shape-config '{"ocpus":2,"memoryInGBs":12}' \
      --image-id "$IMAGE_ID" --subnet-id "$SUBNET_ID" \
      --assign-public-ip true --display-name "$NAME" \
      --boot-volume-size-in-gbs "$BOOT_GB" \
      --metadata "{\"ssh_authorized_keys\":\"$SSH_PUB\"}" --output json 2>&1)

    if echo "$OUT" | grep -q '"id"'; then
      ok=$((ok+1)); echo "$TS SUCCESS attempt $n [$MODE] $FD" | tee -a "$ATTEMPT_LOG"; push_status "$MODE"; exit 0
    elif echo "$OUT" | grep -qi "capacity"; then
      echo "$TS try $n [$MODE] $FD OUT_OF_CAPACITY" | tee -a "$ATTEMPT_LOG"; backoff=0
    elif echo "$OUT" | grep -qi "TooManyRequests\|too many"; then
      backoff=$(( backoff + 120 )); [ $backoff -gt 600 ] && backoff=600
      echo "$TS try $n [$MODE] $FD RATE_LIMITED backoff=${backoff}s" | tee -a "$ATTEMPT_LOG"
    else
      echo "$TS try $n [$MODE] $FD OTHER" | tee -a "$ATTEMPT_LOG"; echo "$OUT" | head -5 | tee -a "$ATTEMPT_LOG"; backoff=0
    fi

    [ $(( n % 5 )) -eq 0 ] && push_status "$MODE"
    sleep $(( INT + backoff ))
  done
done
echo "=== SEGMENT ${SEGMENT:-?} END $(date -u +%H:%M:%SZ) attempts=$n ===" | tee -a "$ATTEMPT_LOG"
push_status "segment-end"
exit 0
