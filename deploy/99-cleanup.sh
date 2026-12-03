#!/usr/bin/env bash
# Delete what the workshop created in this project.
#   ./deploy/99-cleanup.sh         services, images, secrets
#   ./deploy/99-cleanup.sh --all   + uploads bucket (your files) and service accounts
# Your MongoDB Atlas data is not touched: delete the cluster in Atlas if you want.
set -euo pipefail
source "$(dirname "$0")/00-config.sh"

echo "This deletes the Expert Assistant services, images and secrets in ${PROJECT_ID}."
[[ "${1:-}" == "--all" ]] && echo "--all: ALSO deletes gs://${BUCKET} with every uploaded file, and the service accounts."
read -rp "Type the project id to confirm: " CONFIRM
[[ "${CONFIRM}" == "${PROJECT_ID}" ]] || { echo "Aborted."; exit 1; }

for svc in "${WEB_SERVICE}" "${API_SERVICE}"; do
  gcloud run services delete "${svc}" --region "${REGION}" --quiet 2>/dev/null && ok "deleted ${svc}" || true
done
gcloud artifacts repositories delete "${REPO}" --location "${REGION}" --quiet 2>/dev/null && ok "deleted images" || true
for s in "${MONGO_SECRET}" "${JWT_SECRET}"; do
  gcloud secrets delete "${s}" --quiet 2>/dev/null && ok "deleted secret ${s}" || true
done

if [[ "${1:-}" == "--all" ]]; then
  gcloud storage rm -r "gs://${BUCKET}" --quiet 2>/dev/null && ok "deleted gs://${BUCKET}" || true
  gcloud iam service-accounts delete "${RUNTIME_SA}" --quiet 2>/dev/null && ok "deleted ea-runtime" || true
  gcloud iam service-accounts delete "${WEB_SA}" --quiet 2>/dev/null && ok "deleted ea-web" || true
fi
ok "Cleanup finished"
echo "Left in place: the budget alert (Billing → Budgets & alerts) and your Atlas cluster."
