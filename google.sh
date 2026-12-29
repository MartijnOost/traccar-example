#!/bin/bash
# Traccar with a made-up company, on one small server on Google Cloud in Belgium. Run it in Google's Cloud Shell.
#
#   bash google.sh start       makes the server, or brings an older one up to date (about $19 a month, list price).
#                              Run it again and nothing is made twice.
#   bash google.sh ready       says what the server did last
#   bash google.sh logins      shows the logins in this window only
#   bash google.sh visitor     shows the login for visitors, who may only look
#   bash google.sh visitor new   makes a new one; the old one stops at once, also for who is signed in
#   bash google.sh update      gives the server the newest server.sh
#   bash google.sh restart     restarts the server; away for a minute or two
#   bash google.sh renew       makes a new login for visitors and shows it nowhere; the mail service hands it out
#   bash google.sh access      lets the job in .github/workflows/server.yml do update, restart and renew, and nothing else.
#                              Once, and again after the server was made anew. "access off" ends it.
#   bash google.sh tunnel      a way in without the web address: then choose Web Preview, port 8080
#   bash google.sh remove      takes everything away, so nothing costs money any more
#
# update, restart, renew and ready need no Cloud Shell: the job "Server" on GitHub does them.
# From the internet only the web address is open, with Traccar's own sign-in in front. A change to what the server does
# is a merge in this repository; the server looks every minute.
set -euo pipefail
cd "$(dirname "$0")"
NAME=traccar-example ZONE=europe-west1-b REGION=europe-west1 WEB=traccar.transformaitive.com
PROJECT=$(gcloud config get-value project 2>/dev/null)
if [ -z "$PROJECT" ] || [ "$PROJECT" = "(unset)" ]; then echo "Choose a project first: gcloud config set project YOUR-PROJECT"; exit 1; fi
is_there() { gcloud compute "$@" >/dev/null 2>&1; }
AT=/opt/traccar-example
# The key for this way in is made on the spot and ends by itself, so none stays behind on the server.
on_server() { gcloud compute ssh $NAME --zone=$ZONE --tunnel-through-iap --quiet --ssh-key-expire-after=15m --command="$1"; }
update_server() {
  gcloud compute instances add-metadata $NAME --zone=$ZONE --metadata-from-file=startup-script=server.sh --quiet
  echo "The server takes the new version now. This can take a few minutes."
  local told; told=$(on_server "sudo google_metadata_script_runner startup" 2>&1) || { tail -5 <<<"$told"; return 1; }
  tail -5 <<<"$told"
  if grep -q 'startup-script.* failed' <<<"$told"; then echo "The server did not get through server.sh."; return 1; fi
}
new_visitor() { on_server "sudo rm -f $AT/public/_visitor.txt; sudo python3 -B $AT/repo/fleet.py renew && sudo rm -f $AT/done && sudo systemctl start traccar-update.service; sudo systemctl start traccar-update.service"; }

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
    update_server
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
  curl -fsS -m 10 https://$WEB/_status.txt 2>/dev/null || on_server "tail -n 8 $AT/public/_status.txt"
  ;;
update)
  update_server
  ;;
restart)
  # In good order when the server still listens; else the hard way.
  if on_server "sudo systemd-run --on-active=3 systemctl reboot" >/dev/null 2>&1; then echo "The server restarts."
  else echo "The server does not listen. It is restarted the hard way."; gcloud compute instances reset $NAME --zone=$ZONE --quiet; fi
  ;;
renew)
  # What the server answers is not shown: the job's log on GitHub is for anyone.
  if new_visitor >/dev/null 2>&1; then echo "The visitors have a new login. The old one stopped. The server tries it and then hands it to the mail service."
  else echo "The visitors' login could not be renewed."; exit 1; fi
  ;;
access)
  # No key and no password: Google believes GitHub's own statement of which repository, branch and job is asking.
  REPO_ID=1513497074 JOB=MartijnOost/traccar-example/.github/workflows/server.yml@refs/heads/main
  ROBOT=$NAME-job@$PROJECT.iam.gserviceaccount.com NUMBER=$(gcloud projects describe "$PROJECT" --format='value(projectNumber)')
  POOL=projects/$NUMBER/locations/global/workloadIdentityPools/github
  if [ "${2:-}" = off ]; then
    gcloud iam service-accounts delete "$ROBOT" --quiet
    echo "Ended. The job on GitHub can do nothing here any more."; exit 0
  fi
  gcloud services enable iam.googleapis.com iamcredentials.googleapis.com sts.googleapis.com cloudresourcemanager.googleapis.com
  gcloud iam service-accounts describe "$ROBOT" >/dev/null 2>&1 || { gcloud iam service-accounts create $NAME-job --display-name="The job Server of traccar-example on GitHub"; sleep 15; }
  gcloud iam workload-identity-pools describe github --location=global >/dev/null 2>&1 || gcloud iam workload-identity-pools create github --location=global --display-name=GitHub
  WHAT=(--location=global --workload-identity-pool=github --issuer-uri=https://token.actions.githubusercontent.com
    --attribute-mapping=google.subject=assertion.sub,attribute.repository_id=assertion.repository_id
    --attribute-condition="assertion.repository_id == '$REPO_ID' && assertion.workflow_ref == '$JOB'")
  if gcloud iam workload-identity-pools providers describe $NAME --location=global --workload-identity-pool=github >/dev/null 2>&1; then
    gcloud iam workload-identity-pools providers update-oidc $NAME "${WHAT[@]}"
  else gcloud iam workload-identity-pools providers create-oidc $NAME "${WHAT[@]}"; fi
  gcloud iam service-accounts add-iam-policy-binding "$ROBOT" --role=roles/iam.workloadIdentityUser --member="principalSet://iam.googleapis.com/$POOL/attribute.repository_id/$REPO_ID" --format=none
  # On this one server: look, give it a new server.sh or a key to get in, restart. In the project: only see that it is there.
  role() { local do=create; ! gcloud iam roles describe "$1" --project="$PROJECT" >/dev/null 2>&1 || do=update; gcloud iam roles $do "$1" --project="$PROJECT" --title="$2" --permissions="$3" --stage=GA --quiet --format=none; }
  role traccar_job_server "The job Server, on its server" compute.instances.get,compute.instances.setMetadata,compute.instances.reset
  role traccar_job_project "The job Server, in the project" compute.projects.get,compute.zoneOperations.get
  # Google needs a moment before it knows a new role everywhere.
  for try in 1 2 3 4 5 6; do
    gcloud compute instances add-iam-policy-binding $NAME --zone=$ZONE --member="serviceAccount:$ROBOT" --role="projects/$PROJECT/roles/traccar_job_server" --format=none && break
    [ $try -lt 6 ] || { echo "The rights could not be given. Run this again."; exit 1; }
    sleep 20
  done
  gcloud projects add-iam-policy-binding "$PROJECT" --member="serviceAccount:$ROBOT" --role="projects/$PROJECT/roles/traccar_job_project" --condition=None --format=none
  # The tunnel to this one server. gcloud has no command for that, so it is asked of Google directly.
  ID=$(gcloud compute instances describe $NAME --zone=$ZONE --format='value(id)')
  tunnel() { curl -fsS -X POST -H "Authorization: Bearer $(gcloud auth print-access-token)" -H "Content-Type: application/json" -d "$2" "https://iap.googleapis.com/v1/projects/$NUMBER/iap_tunnel/zones/$ZONE/instances/$ID:$1"; }
  NEW=$(tunnel getIamPolicy '{}' | python3 -c 'import json, sys
policy, who, role = json.load(sys.stdin), "serviceAccount:" + sys.argv[1], "roles/iap.tunnelResourceAccessor"
have = policy.setdefault("bindings", [])
if not any(b["role"] == role and who in b["members"] for b in have): have.append({"role": role, "members": [who]})
print(json.dumps({"policy": policy}))' "$ROBOT")
  tunnel setIamPolicy "$NEW" >/dev/null
  echo; echo "Done. For .github/workflows/server.yml, and no secret:"; echo "PROJECT=$PROJECT NUMBER=$NUMBER"
  ;;
tunnel)
  echo "Leave this running. Choose Web Preview at the top right of Cloud Shell, then 'Preview on port 8080'. Ctrl+C closes it."
  gcloud compute start-iap-tunnel $NAME 8082 --local-host-port=localhost:8080 --zone=$ZONE
  ;;
logins)
  on_server "sudo cat /etc/traccar-example/logins.json"
  ;;
visitor)
  if [ "${2:-}" = new ]; then
    echo "Making a new login. This takes about a minute."
    new_visitor
  fi
  echo "Send this to who asked for it: https://$WEB"
  on_server "sudo python3 -c 'import json; v = json.load(open(\"/etc/traccar-example/logins.json\"))[\"visitor\"]; print(\"Email:   \", v[\"email\"]); print(\"Password:\", v[\"password\"])'"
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
*) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//' ;;
esac
