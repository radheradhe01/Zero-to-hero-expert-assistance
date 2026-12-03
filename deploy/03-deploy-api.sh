#!/usr/bin/env bash
# Build the FastAPI container and deploy it to Cloud Run.
set -euo pipefail
source "$(dirname "$0")/00-config.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

for s in "${MONGO_SECRET}" "${JWT_SECRET}"; do
  gcloud secrets describe "${s}" >/dev/null 2>&1 || die "Secret '${s}' is missing." "Run ./deploy/02-create-secrets.sh first."
done

IMAGE="${IMAGE_BASE}/api:${TAG}"
build_and_push "${ROOT}/backend" "${IMAGE}"

# Keep the CORS origin pointing at the web app once it exists.
WEB_URL="$(service_url "${WEB_SERVICE}")"
FRONTEND_ORIGIN="${WEB_URL:-http://localhost:3000}"

step "Deploying ${API_SERVICE} to Cloud Run (${REGION})"
# Flags worth reading:
#   --min-instances 0     scales to zero: no traffic, no bill
#   --max-instances       can never run away with your credit
#   --service-account     runs as ea-runtime (least privilege)
#   --set-secrets         Atlas string + JWT key injected from Secret Manager
#   --add-volume          the uploads bucket appears as the folder /mnt/uploads

# When the API fails to start, or starts but can't reach the database,
# read its logs and say why in plain words. $1 = what went wrong.
explain_failure() {
  local what="${1:-The API did not start}" rev logs
  rev="$(gcloud run services describe "${API_SERVICE}" --region "${REGION}" \
           --format='value(status.latestCreatedRevisionName)' 2>/dev/null || true)"
  printf '\n\033[1;31m✖ %s. Reading its logs%s...\033[0m\n' "${what}" "${rev:+ (${rev})}"
  sleep 10   # logs reach Cloud Logging a few seconds late
  logs="$(gcloud logging read "resource.type=\"cloud_run_revision\" AND resource.labels.service_name=\"${API_SERVICE}\"${rev:+ AND resource.labels.revision_name=\"${rev}\"}" \
            --freshness=30m --limit=200 --format='value(textPayload)' 2>/dev/null || true)"
  if grep -qiE 'bad auth|authentication failed' <<<"${logs}"; then
    warn "Atlas rejected the username or password in your connection string."
    echo "  Fix: Atlas → Database Access → eaadmin → Edit → Autogenerate a new password → Update User."
    echo "       Then ./deploy/02-create-secrets.sh (paste the new string) and ./deploy/03-deploy-api.sh"
  elif grep -qiE 'not authorized|Unauthorized' <<<"${logs}"; then
    warn "The Atlas user is not allowed to use the database."
    echo "  Fix: Atlas → Database Access → eaadmin → Edit → Built-in Role: Atlas admin (or Read and write to any database) → Update User."
    echo "       Then ./deploy/03-deploy-api.sh"
  elif grep -qiE 'ServerSelectionTimeout|timed out|No servers|SSL handshake|AutoReconnect|NetworkTimeout|connection (closed|reset)' <<<"${logs}"; then
    warn "Cloud Run could not reach your Atlas cluster."
    echo "  Fix: Atlas → Security → Network Access → Add IP Address → Allow access from anywhere (0.0.0.0/0)."
    echo "       Wait until it says Active, check the cluster is Active, then ./deploy/03-deploy-api.sh"
  elif grep -qiE 'InvalidURI|ConfigurationError|DNS|does not exist' <<<"${logs}"; then
    warn "The connection string is not valid (a part missing, or <db_password> left in)."
    echo "  Fix: copy it again from Atlas → Connect → Drivers, then ./deploy/02-create-secrets.sh and ./deploy/03-deploy-api.sh"
  elif grep -qiE 'Field required' <<<"${logs}"; then
    warn "A secret did not reach the API."
    echo "  Fix: ./deploy/02-create-secrets.sh, then ./deploy/03-deploy-api.sh"
  elif grep -qiE 'permission denied|mount' <<<"${logs}"; then
    warn "The uploads bucket could not be mounted."
    echo "  Fix: ./deploy/01-setup-project.sh, then ./deploy/03-deploy-api.sh"
  else
    warn "No known cause found. Post the log lines below in the WhatsApp group."
  fi
  # gcloud lists newest first: take the newest 15 and print them oldest first.
  printf '\nLast log lines:\n'
  grep -v '^$' <<<"${logs}" | head -15 | awk '{l[NR]=$0} END {for (i=NR; i>0; i--) print "  │ " l[i]}'
  exit 1
}

gcloud run deploy "${API_SERVICE}" \
  --image "${IMAGE}" \
  --region "${REGION}" \
  --service-account "${RUNTIME_SA}" \
  --allow-unauthenticated \
  --port 8080 \
  --cpu 1 --memory 512Mi \
  --concurrency 80 \
  --min-instances 0 --max-instances "${MAX_INSTANCES}" \
  --cpu-throttling \
  --timeout 60 \
  --execution-environment gen2 \
  --set-secrets "MONGODB_URI=${MONGO_SECRET}:latest,JWT_SECRET_KEY=${JWT_SECRET}:latest" \
  --set-env-vars "COOKIE_SECURE=true,UPLOAD_DIR=/mnt/uploads,FRONTEND_ORIGIN=${FRONTEND_ORIGIN}" \
  --clear-volumes \
  --add-volume "name=uploads,type=cloud-storage,bucket=${BUCKET},mount-path=/mnt/uploads,mount-options=uid=${APP_UID};gid=${APP_UID}" \
  --labels app=expert-assistant,tier=api \
  --quiet || explain_failure "The API did not start"

API_URL="$(service_url "${API_SERVICE}")"
step "Health check (the API pings MongoDB Atlas)"
CODE=000
for try in 1 2 3 4 5 6; do   # up to ~30 s: covers a cold start
  BODY="$(curl -sS -m 40 -w '\n%{http_code}' "${API_URL}/api/health" 2>&1 || true)"
  CODE="${BODY##*$'\n'}"; BODY="${BODY%$'\n'*}"
  [[ "${CODE}" == "200" ]] && break
  echo "  try ${try}: HTTP ${CODE} ${BODY}"
  sleep 5
done
if [[ "${CODE}" != "200" ]]; then
  explain_failure "The API is running but its health check fails (HTTP ${CODE})"
fi
echo "${BODY}"
ok "API live at ${API_URL}   (interactive docs: ${API_URL}/docs)"
printf '\nNext: ./deploy/04-deploy-web.sh\n'
