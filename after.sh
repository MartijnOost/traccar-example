#!/bin/bash
# After the job "Server" did something: waits until the system itself answers and the visitors' login is there again for the
# mail service, and shows the status page. That page and this log are for anyone; neither has a login in it.
#
#   bash after.sh https://address what-was-done /an/address/of/the/system/itself
set -euo pipefail
web=$1 what=$2 inside=$3
# The status page is there before the system has started. A refusal to a stranger is an answer too; 502 is not.
answers() { local code; code=$(curl -sS -m 10 -o /dev/null -w '%{http_code}' "$web$inside" 2>/dev/null) || return 1; [ "$code" -ge 200 ] && [ "$code" -lt 500 ]; }
[ "$what" = ready ] || sleep "${FIRST:-60}"
for _ in $(seq "${TRIES:-60}"); do
  if answers && curl -fsS -m 10 -o /dev/null "$web/_visitor.txt" 2>/dev/null; then
    curl -fsS -m 10 "$web/_status.txt" | tail -n 8; echo "It is well: the system answers, and the visitors' login was tried and holds."; exit 0
  fi
  sleep "${PAUSE:-10}"
done
echo "It is not well. The system does not answer, or there is no visitors' login that was tried and holds."
curl -sS -m 10 "$web/_status.txt" | tail -n 8 || true
exit 1
