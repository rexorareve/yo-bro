#!/usr/bin/env bash
set -uo pipefail
NAME="rexorareve-oci"
AD="${AD:-vTIl:AP-HYDERABAD-1-AD-1}"
echo "== checking if $NAME already exists =="
EXIST=$(oci search resource structured-search \
  --query-text "query instance resources where displayName = '$NAME'" \
  --limit 5 --output json 2>/dev/null | python3 -c "import sys,json;d=json.load(sys.stdin).get('data',{}).get('items',[]);print(d[0]['identifier'] if d else '')" )
if [ -n "$EXIST" ]; then
  echo "ALREADY EXISTS: $EXIST -> nothing to do"; exit 0
fi
echo "== launching $NAME (2 OCPU / 12 GB) =="
OUT=$(oci compute instance launch \
  --compartment-id "$COMPARTMENT" \
  --availability-domain "$AD" \
  --shape VM.Standard.A1.Flex \
  --shape-config '{"ocpus":2,"memoryInGBs":12}' \
  --image-id "$IMAGE_ID" \
  --subnet-id "$SUBNET_ID" \
  --assign-public-ip true \
  --display-name "$NAME" \
  --boot-volume-size-in-gbs 200 \
  --metadata "{\"ssh_authorized_keys\":\"$SSH_PUB\"}" \
  --output json 2>&1)
if echo "$OUT" | grep -q '"id"'; then
  echo "SUCCESS"; echo "$OUT" | head -30
elif echo "$OUT" | grep -qi "capacity"; then
  echo "OUT_OF_CAPACITY (normal) — next run in ~30 min"
else
  echo "OTHER ERROR:"; echo "$OUT" | head -20
fi
exit 0
