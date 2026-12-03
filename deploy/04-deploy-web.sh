#!/usr/bin/env bash
# Build the Next.js app (with the API URL baked in) and deploy it to Cloud Run,
# then point the API's CORS setting at the web URL.
set -euo pipefail
source "$(dirname "$0")/00-config.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

API_URL="$(service_url "${API_SERVICE}")"
[[ -n "${API_URL}" ]] || die "The API is not deployed yet." "Run ./deploy/03-deploy-api.sh first."

IMAGE="${IMAGE_BASE}/web:${TAG}"
# next.config.ts forwards /api/* to BACKEND_URL. It is read at build time,
# so the API URL goes in as a build argument.
build_and_push "${ROOT}/frontend" "${IMAGE}" "BACKEND_URL=${API_URL}"

step "Deploying ${WEB_SERVICE} (forwards /api/* to ${API_URL})"
gcloud run deploy "${WEB_SERVICE}" \
  --image "${IMAGE}" \
  --region "${REGION}" \
  --service-account "${WEB_SA}" \
  --allow-unauthenticated \
  --port 8080 \
  --cpu 1 --memory 512Mi \
  --min-instances 0 --max-instances "${MAX_INSTANCES}" \
  --cpu-throttling \
  --labels app=expert-assistant,tier=web \
  --quiet

WEB_URL="$(service_url "${WEB_SERVICE}")"

step "Pointing the API's CORS setting at the web app"
gcloud run services update "${API_SERVICE}" --region "${REGION}" \
  --update-env-vars "FRONTEND_ORIGIN=${WEB_URL}" --quiet >/dev/null \
  || die "The website is live at ${WEB_URL}, but restarting the API failed." \
         "Run ./deploy/03-deploy-api.sh: it redeploys the API and explains what is wrong."

step "Checking the website can reach the API through its own URL"
if ! curl -fsS --retry 5 --retry-delay 5 -m 40 "${WEB_URL}/api/health"; then
  echo
  die "The website is live, but the API behind it is not healthy." \
      "Run ./deploy/03-deploy-api.sh: it checks the API and explains what is wrong."
fi
echo

ok "Web app live at ${WEB_URL}"
printf '\n🎉 Open it, click Account → Register, then try Tasks, Notes, Calendar and AI Assistant uploads.\n'
printf 'Next: ./deploy/05-smoke-test.sh\n'
