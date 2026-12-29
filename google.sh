#!/bin/bash
# Traccar with a made-up company, on one small server on Google Cloud in Belgium. Run it in Google's Cloud Shell.
#
#   bash google.sh start       makes the server, or brings an older one up to date (about $19 a month, list price).
#                              Run it again and nothing is made twice.
#   bash google.sh ready       says what the server did last
#   bash google.sh logins      shows the logins in this window only
#   bash google.sh visitor     shows the login for visitors, who may only look
#   bash google.sh visitor new   makes a new one; the old one stops at once, also for who is signed in
#   bash google.sh tunnel      a way in without the web address: then choose Web Preview, port 8080
#   bash google.sh remove      takes everything away, so nothing costs money any more
#
# From the internet only the web address is open, with Traccar's own sign-in in front. A change to what the server does
# is a merge in this repository; the server looks every minute.
set -euo pipefail
cd "$(dirname "$0")"
NAME=traccar-example ZONE=europe-west1-b REGION=europe-west1 WEB=traccar.transformaitive.com
PROJECT=$(gcloud config get-value project 2>/dev/null)
if [ -z "$PROJECT" ] || [ "$PROJECT" = "(unset)" ]; then echo "Choose a project first: gcloud config set project YOUR-PROJECT"; exit 1; fi
is_there() { gcloud compute "$@" >/dev/null 2>&1; }

case "${1:-}" in
start)
  gcloud services enable compute.googleapis.com iap.googleapis.com
  is_there networks describe $NAME || gcloud compute networks create $NAME --subnet-mode=custom
  is_there networks subnets describe $NAME --region=$REGION || gcloud compute networks subnets create $NAME --network=$NAME --region=$REGION --range=10.10.0.0/24
  # 35.235.240.0/20 is Google's own sign-in tunnel: the only way to the machine itself.
  is_there firewall-rules describe $NAME-tunnel || gcloud compute firewall-rules create $NAME-tunnel --network=$NAME --direction=INGRESS --action=allow --rules=tcp:22,tcp:8082 --source-ranges=35.235.240.0/20
  is_there firewall-rules describe $NAME-web || gcloud compute firewall-rules create $NAME-web --network=$NAME --direction=INGRESS --action=allow --rules=tcp:80,tcp:443 --source-ranges=0.0.0.0/0
  if is_there instances describe $NAME --zone=$ZONE; then
    IP=$(gcloud compute instances describe $NAME --zone=$ZONE --format='value(networkInterfaces[0].accessConfigs[0].natIP)')
    # Keep the address it has, so the web address goes on working after a restart.
    is_there addresses describe $NAME --region=$REGION || gcloud compute addresses create $NAME --region=$REGION --addresses="$IP"
    gcloud compute instances add-metadata $NAME --zone=$ZONE --metadata-from-file=startup-script=server.sh
    echo "The server takes the new version now. This can take a few minutes."
    gcloud compute ssh $NAME --zone=$ZONE --tunnel-through-iap --command="sudo google_metadata_script_runner startup" 2>&1 | tail -5
  else
    is_there addresses describe $NAME --region=$REGION || gcloud compute addresses create $NAME --region=$REGION
    IP=$(gcloud compute addresses describe $NAME --region=$REGION --format='value(address)')
    gcloud compute instances create $NAME --zone=$ZONE --machine-type=e2-small \
      --image-family=ubuntu-2404-lts-amd64 --image-project=ubuntu-os-cloud --boot-disk-size=20GB --boot-disk-type=pd-balanced \
      --subnet=$NAME --address="$IP" --no-service-account --no-scopes --shielded-secure-boot \
      --metadata-from-file=startup-script=server.sh
  fi
  echo; echo "Done. The server's address is $IP. $WEB has to point to it."
  ;;
ready)
  curl -fsS -m 10 https://$WEB/_status.txt 2>/dev/null || gcloud compute ssh $NAME --zone=$ZONE --tunnel-through-iap --command="tail -n 8 /opt/traccar-example/public/_status.txt"
  ;;
tunnel)
  echo "Leave this running. Choose Web Preview at the top right of Cloud Shell, then 'Preview on port 8080'. Ctrl+C closes it."
  gcloud compute start-iap-tunnel $NAME 8082 --local-host-port=localhost:8080 --zone=$ZONE
  ;;
logins)
  gcloud compute ssh $NAME --zone=$ZONE --tunnel-through-iap --command="sudo cat /etc/traccar-example/logins.json"
  ;;
visitor)
  SSH="gcloud compute ssh $NAME --zone=$ZONE --tunnel-through-iap"; AT=/opt/traccar-example
  if [ "${2:-}" = new ]; then
    echo "Making a new login. This takes about a minute."
    $SSH --command="sudo rm -f $AT/public/_visitor.txt; sudo python3 -B $AT/repo/fleet.py renew && sudo rm -f $AT/done && sudo systemctl start traccar-update.service; sudo systemctl start traccar-update.service"
  fi
  echo "Send this to who asked for it: https://$WEB"
  $SSH --command="sudo python3 -c 'import json; v = json.load(open(\"/etc/traccar-example/logins.json\"))[\"visitor\"]; print(\"Email:   \", v[\"email\"]); print(\"Password:\", v[\"password\"])'"
  ;;
remove)
  read -rp "This removes the server and everything on it, in project $PROJECT. Type yes: " yes
  [ "$yes" = yes ] || { echo "Nothing was removed."; exit 0; }
  if is_there instances describe $NAME --zone=$ZONE; then gcloud compute instances delete $NAME --zone=$ZONE --quiet; fi
  if is_there addresses describe $NAME --region=$REGION; then gcloud compute addresses delete $NAME --region=$REGION --quiet; fi
  for rule in tunnel web; do if is_there firewall-rules describe $NAME-$rule; then gcloud compute firewall-rules delete $NAME-$rule --quiet; fi; done
  if is_there networks subnets describe $NAME --region=$REGION; then gcloud compute networks subnets delete $NAME --region=$REGION --quiet; fi
  if is_there networks describe $NAME; then gcloud compute networks delete $NAME --quiet; fi
  echo "Removed. $WEB still points to the old address: take that away too."
  ;;
*) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//' ;;
esac
