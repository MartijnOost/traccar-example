#!/bin/bash
# After the job "Server" did something: waits until the web address answers and the visitors' login is there again for the
# mail service, and shows the status page. That page and this log are for anyone; neither has a login in it.
#
#   bash after.sh https://address what-was-done
set -euo pipefail
web=$1 what=$2
[ "$what" = ready ] || sleep "${FIRST:-60}"
for _ in $(seq "${TRIES:-60}"); do
  if curl -fsS -m 10 -o /dev/null "$web/_status.txt" 2>/dev/null && curl -fsS -m 10 -o /dev/null "$web/_visitor.txt" 2>/dev/null; then
    curl -fsS -m 10 "$web/_status.txt" | tail -n 8; echo "It is well: the web address answers, and the visitors' login was tried and holds."; exit 0
  fi
  sleep "${PAUSE:-10}"
done
echo "It is not well. The web address does not answer, or there is no visitors' login that was tried and holds."
curl -sS -m 10 "$web/_status.txt" | tail -n 8 || true
exit 1
