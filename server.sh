#!/bin/bash
# Google runs this as root at every start of the server. It only makes sure that the server has this repository and
# looks at it every minute. What the server then does is in update.sh, so a change to that needs a merge and nothing else.
set -euo pipefail
export HOME=/root
BASE=/opt/traccar-example
REPO=https://github.com/MartijnOost/traccar-example

if ! command -v docker >/dev/null || ! command -v git >/dev/null; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -q
  apt-get install -yq docker.io git
fi
mkdir -p "$BASE"
[ -d "$BASE/repo/.git" ] || git clone -q --depth 1 "$REPO" "$BASE/repo"

cat > /etc/systemd/system/traccar-update.service <<UNIT
[Unit]
Description=Keeps the Traccar example as its repository says
After=docker.service network-online.target
[Service]
Type=oneshot
TimeoutStartSec=30min
ExecStart=/bin/bash $BASE/repo/update.sh
UNIT
cat > /etc/systemd/system/traccar-update.timer <<UNIT
[Unit]
Description=Every minute
[Timer]
OnBootSec=30
OnCalendar=minutely
[Install]
WantedBy=timers.target
UNIT
# The first version drove the vehicles with a timer of its own. That is part of update.sh now.
systemctl disable --now traccar-drive.timer 2>/dev/null || true
rm -f /etc/systemd/system/traccar-drive.*
systemctl daemon-reload
systemctl enable --now traccar-update.timer
systemctl start traccar-update.service
