#!/bin/bash
# Timeline recorder for incident drills. Run inside WSL; prints one line per poll.
#   scenarios/observe.sh <seconds> [alert-name-to-wait-for] [firing|resolved]
# Stops early when the named alert reaches the wanted state, printing "REACHED".
DURATION="${1:-900}"
WANT_ALERT="${2:-}"
WANT_STATE="${3:-firing}"
DB=10.10.0.12
end=$(( $(date +%s) + DURATION ))

while [ "$(date +%s)" -lt "$end" ]; do
  firing=$(curl -s 127.0.0.1:8880/api/v1/alerts | python3 -c '
import json, sys
a = json.load(sys.stdin)["data"]["alerts"]
print(",".join(sorted(x["name"] for x in a if x["state"] == "firing")) or "-")')
  pending=$(curl -s 127.0.0.1:8880/api/v1/alerts | python3 -c '
import json, sys
a = json.load(sys.stdin)["data"]["alerts"]
print(",".join(sorted(x["name"] for x in a if x["state"] == "pending")) or "-")')
  db=$(timeout 15 ssh -o BatchMode=yes -o ConnectTimeout=5 -o ControlPath=none "ops@$DB" \
    'sudo -u postgres psql -X -At -F "|" -c "SELECT archived_count, failed_count, coalesce(last_failed_wal, \$\$-\$\$) FROM pg_stat_archiver"; sudo du -sm /var/lib/postgresql/16/main/pg_wal | cut -f1' \
    2>/dev/null | paste -sd'|')
  ok=$(curl -s '127.0.0.1:8428/api/v1/query?query=sum(rate(bank_loadgen_transfers_total%7Bresult%3D%22ok%22%7D%5B2m%5D))' \
    | python3 -c 'import json,sys; r=json.load(sys.stdin)["data"]["result"]; print(round(float(r[0]["value"][1]),2) if r else "-")')
  echo "$(date '+%T') firing=$firing pending=$pending archived|failed|last_failed_wal|pg_wal_MB=$db transfers_ok/s=$ok"
  if [ -n "$WANT_ALERT" ]; then
    if [ "$WANT_STATE" = firing ] && [[ ",$firing," == *",$WANT_ALERT,"* ]]; then echo "REACHED $(date '+%T')"; exit 0; fi
    if [ "$WANT_STATE" = resolved ] && [[ ",$firing," != *",$WANT_ALERT,"* ]]; then echo "REACHED $(date '+%T')"; exit 0; fi
  fi
  sleep 30
done
echo "TIMEOUT $(date '+%T')"
