#!/bin/bash
# Runs on the server every minute. Takes what is new on main, and does something only when that, or the server, asks for it.
# Whatever happens, https://<address>/_status.txt says what the server did last. No login or password is ever in it.
main() {
  set -euo pipefail
  export HOME=/root
  BASE=${BASE:-/opt/traccar-example}
  REPO=$BASE/repo
  ADDRESS=${ADDRESS:-traccar.transformaitive.com}
  TRACCAR=traccar/traccar:6.18.1-ubuntu
  CADDY=caddy:2.10-alpine
  PYTHON=python:3.13-alpine
  exec 9>"$BASE/lock"; flock -n 9 || exit 0
  mkdir -p "$BASE/data" "$BASE/public" "$BASE/caddy"
  STATUS=$BASE/public/_status.txt
  say() { echo "$(date -u +'%d %b %H:%M:%S') $*" | tee -a "$STATUS"; tail -n 40 "$STATUS" > "$STATUS.new"; cat "$STATUS.new" > "$STATUS"; }
  trap 'say "STOPPED at line $LINENO of update.sh. It tries again in a minute."' ERR

  # A minute without GitHub is no reason to stop: the server goes on with what it has.
  if [ -z "${NO_FETCH:-}" ] && git -C "$REPO" fetch -q --depth 1 origin main 2>/dev/null; then git -C "$REPO" reset -q --hard FETCH_HEAD; fi
  local now; now=$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null || echo none)

  # Traccar. It is made again only when its version, its settings or the way it is started changed; its data stays.
  local want; want=$(cat "$REPO/traccar.xml" <(echo "$TRACCAR v2") | sha256sum | cut -c1-16)
  if [ "$(docker inspect -f '{{index .Config.Labels "want"}}' traccar 2>/dev/null || true)" != "$want" ]; then
    say "starting Traccar for $now"
    docker pull -q "$TRACCAR" >/dev/null
    docker stop -t 60 traccar >/dev/null 2>&1 || true
    docker rm traccar >/dev/null 2>&1 || true
    docker run -d --name traccar --label "want=$want" --restart always --memory 1400m \
      --log-opt max-size=10m --log-opt max-file=2 \
      -v "$BASE/data:/opt/traccar/data" -v "$REPO/traccar.xml:/opt/traccar/conf/traccar.xml:ro" \
      -p 8082:8082 -p 127.0.0.1:5055:5055 \
      "$TRACCAR" -Xmx700m -jar tracker-server.jar conf/traccar.xml >/dev/null
    rm -f "$BASE/done"
  fi

  # The made-up company: once per version of this repository, and it changes nothing when the company is there.
  # The minute that takes a new version still runs the old update.sh, so a missing visitors' login is looked at by itself.
  if [ "$(cat "$BASE/done" 2>/dev/null || true)" != "$now" ] || [ ! -s "$BASE/visitor" ]; then
    for _ in $(seq 120); do curl -fs http://127.0.0.1:8082/api/server >/dev/null && break; sleep 1; done
    say "$(python3 "$REPO/fleet.py" setup 2>&1 | tail -1)"
    python3 "$REPO/fleet.py" ready
    # The login for visitors. When it can't be made, the rest goes on and the next minute tries again.
    if python3 "$REPO/fleet.py" visitor > "$BASE/visitor.new" 2>/dev/null; then
      mv "$BASE/visitor.new" "$BASE/visitor"
      echo "$now" > "$BASE/done"
      say "READY with $now"
    else
      say "The visitors' login could not be made. It tries again in a minute."
    fi
  fi

  # Harbour's explorer (harbour-pilot) may try things here with a few of the logins, never the owner's. They are locked with
  # Harbour's public key, so what stands at /_explorer.txt can be opened by Harbour alone. Looked at every ten minutes, and
  # made again only when that key or the logins changed. Without Harbour everything here goes on as it was.
  local key=$BASE/harbour.pem lines=$BASE/public/_explorer.txt
  if [ ! -s "$lines" ] || [ "$(date +%M | tail -c 2)" = 0 ]; then
    if curl -fsS -m 10 "${HARBOUR_KEY:-https://ati.harbour.transformaitive.nl/ati/explore/key}" -o "$key" 2>/dev/null && grep -q "BEGIN PUBLIC KEY" "$key"; then
      want=$(cat "$key" "${TRACCAR_KEYS:-/etc/traccar-example/logins.json}" "$REPO/fleet.py" | sha256sum | cut -c1-16)
      if [ ! -s "$lines" ] || [ "$(cat "$BASE/locked" 2>/dev/null || true)" != "$want" ]; then
        if python3 -B "$REPO/fleet.py" lock "$key" > "$BASE/locked.new" 2>/dev/null; then
          cat "$BASE/locked.new" > "$lines"; chmod 644 "$lines"; echo "$want" > "$BASE/locked"
          say "handed the explorer's logins to Harbour, locked"
        fi
      fi
    fi
  fi

  # The page where a visitor chooses a password. Made again when its code changed.
  if [ -s "$BASE/visitor" ]; then
    want=$(cat "$REPO/door.py" "$REPO/welcome.html" "$REPO/fleet.py" <(echo "$PYTHON ${MAIL_SERVICE:-} v1") | sha256sum | cut -c1-16)
    if [ "$(docker inspect -f '{{index .Config.Labels "want"}}' door 2>/dev/null || true)" != "$want" ]; then
      docker pull -q "$PYTHON" >/dev/null
      docker rm -f door >/dev/null 2>&1 || true
      mkdir -p "$BASE/door"; chmod 700 "$BASE/door"
      docker run -d --name door --label "want=$want" --restart always --network host --init --memory 100m --read-only --cap-drop ALL \
        --log-opt max-size=1m --log-opt max-file=2 -e SANDBOX=deliveries -e SOFTWARE=fleet -e MAIL_SERVICE="${MAIL_SERVICE:-}" -e TRACCAR_KEYS=/keys/logins.json \
        -v "$REPO:/app:ro" -v "$(dirname "${TRACCAR_KEYS:-/etc/traccar-example/logins.json}"):/keys:ro" -v "$BASE/door:/state" "$PYTHON" python3 -B /app/door.py >/dev/null
      say "opened the page where a visitor chooses a password"
    fi
  fi

  # The web address. Only when it points to this server, or the certificate is asked for in vain.
  local mine points visitor; visitor=$(cat "$BASE/visitor" 2>/dev/null || echo 0)
  mine=${MY_ADDRESS:-$(curl -fs -H "Metadata-Flavor: Google" http://metadata.google.internal/computeMetadata/v1/instance/network-interfaces/0/access-configs/0/external-ip || true)}
  points=$(getent ahostsv4 "$ADDRESS" | awk 'NR==1{print $1}' || true)
  if [ -n "$mine" ] && [ "$points" = "$mine" ]; then
    want=$(cat "$REPO/Caddyfile" <(echo "$CADDY $ADDRESS $visitor v2") | sha256sum | cut -c1-16)
    if [ "$(docker inspect -f '{{index .Config.Labels "want"}}' caddy 2>/dev/null || true)" != "$want" ]; then
      say "opening https://$ADDRESS"
      docker pull -q "$CADDY" >/dev/null
      docker rm -f caddy >/dev/null 2>&1 || true
      docker run -d --name caddy --label "want=$want" --restart always --network host --memory 200m \
        --log-opt max-size=10m --log-opt max-file=2 -e ADDRESS="$ADDRESS" -e VISITOR="$visitor" \
        -v "$REPO/Caddyfile:/etc/caddy/Caddyfile:ro" -v "$BASE/caddy:/data" -v "$BASE/public:/public:ro" "$CADDY" >/dev/null
    fi
    # Is the visitors' login held to looking? Tried through the web address, once for every new version of anything above.
    if [ "$visitor" != 0 ] && [ "$(cat "$BASE/checked" 2>/dev/null || true)" != "$now $want" ]; then
      local told; sleep "${CHECK_AFTER:-8}"
      told=$(python3 "$REPO/fleet.py" check "$ADDRESS" 2>&1 | tail -1) && echo "$now $want" > "$BASE/checked" || true
      say "$(cut -c1-200 <<<"$told")"
    fi

    # The mail service sends the visitors' login to who asks for it. It reads it here, locked with its public key (visitor-key.pem),
    # so nobody else can open it. The file is there only while the login has been tried and holds; else there is none.
    local give=$BASE/public/_visitor.txt
    if [ -s "$REPO/visitor-key.pem" ] && [ "$(cat "$BASE/checked" 2>/dev/null || true)" = "$now $want" ]; then
      local seal; seal=$(cat "$REPO/visitor-key.pem" "${TRACCAR_KEYS:-/etc/traccar-example/logins.json}" "$REPO/fleet.py" | sha256sum | cut -c1-16)
      if [ ! -s "$give" ] || [ "$(cat "$BASE/given" 2>/dev/null || true)" != "$seal" ]; then
        if python3 -B "$REPO/fleet.py" lock-visitor "$REPO/visitor-key.pem" > "$BASE/given.new" 2>/dev/null; then
          chmod 644 "$BASE/given.new"; mv "$BASE/given.new" "$give"; echo "$seal" > "$BASE/given"
          say "handed the visitors' login to the mail service, locked"
        else
          rm -f "$give"
        fi
      fi
    else
      rm -f "$give"
    fi
  fi

  python3 "$REPO/fleet.py" drive
}
main "$@"; exit
