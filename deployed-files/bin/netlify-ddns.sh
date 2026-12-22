#!/usr/bin/env bash
set -euo pipefail

# shellcheck source=/dev/null
source "$HOME/.config/netlify-ddns/env"

API="https://api.netlify.com/api/v1"
HOST="${SUBDOMAIN}.${DOMAIN}"
auth=(-H "Authorization: Bearer ${NETLIFY_TOKEN}" -H "Content-Type: application/json")

# 1. Current public IPv4
ip=$(curl -4 -fsS --max-time 10 https://api.ipify.org)
[[ $ip =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || { echo "Bad IP response: '$ip'" >&2; exit 1; }

# 2. Find the DNS zone and existing A records for the host
zone_id=$(curl -fsS "${auth[@]}" "$API/dns_zones" \
  | jq -r --arg d "$DOMAIN" '.[] | select(.name==$d) | .id')
[[ -n $zone_id ]] || { echo "DNS zone for $DOMAIN not found" >&2; exit 1; }

records=$(curl -fsS "${auth[@]}" "$API/dns_zones/$zone_id/dns_records")
current=$(jq -r --arg h "$HOST" \
  '[.[] | select(.type=="A" and .hostname==$h)] | .[0].value // empty' <<<"$records")

# 3. Nothing to do if unchanged
[[ $current == "$ip" ]] && exit 0

old_ids=$(jq -r --arg h "$HOST" \
  '.[] | select(.type=="A" and .hostname==$h) | .id' <<<"$records")

# 4. Create the new record first, then remove the old ones
body=$(jq -n --arg h "$HOST" --arg v "$ip" --argjson t "$TTL" \
  '{type:"A", hostname:$h, value:$v, ttl:$t}')
curl -fsS -X POST "${auth[@]}" -d "$body" \
  "$API/dns_zones/$zone_id/dns_records" >/dev/null

for id in $old_ids; do
  curl -fsS -X DELETE "${auth[@]}" "$API/dns_zones/$zone_id/dns_records/$id" >/dev/null
done

echo "$(date -Is) $HOST: ${current:-none} -> $ip"