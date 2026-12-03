#!/usr/bin/env bash
# One-time project setup: APIs, image registry, uploads bucket, service identities.
# Safe to re-run: every step checks before it creates.
set -euo pipefail
source "$(dirname "$0")/00-config.sh"

step "Project: ${PROJECT_ID}   Region: ${REGION}"

step "Checking billing is linked (your \$5 credit lives on the billing account)"
# The billing check itself needs the Cloud Billing API; switch it on first so
# gcloud doesn't stop to ask.
gcloud services enable cloudbilling.googleapis.com --quiet >/dev/null 2>&1 || true
BILLING="$(gcloud billing projects describe "${PROJECT_ID}" --format='value(billingEnabled)' 2>/dev/null || true)"
[[ "${BILLING}" == "True" ]] || die "Billing is not enabled on ${PROJECT_ID}." \
  "Console → Billing → Link a billing account → pick the one your credit created." \
  "Then run this script again."
ok "Billing linked"

step "Enabling APIs (about 1 minute the first time)"
gcloud services enable \
  run.googleapis.com \
  artifactregistry.googleapis.com \
  cloudbuild.googleapis.com \
  secretmanager.googleapis.com \
  storage.googleapis.com \
  iam.googleapis.com \
  cloudresourcemanager.googleapis.com \
  cloudbilling.googleapis.com \
  billingbudgets.googleapis.com \
  logging.googleapis.com \
  || die "Could not enable the APIs." "Wait a minute (billing can take that long to apply), then run this script again."
ok "APIs enabled"

step "Making sure paid image scanning is OFF (billed per pushed image)"
ENABLED="$(gcloud services list --enabled --format='value(config.name)' 2>/dev/null || true)"
for paid in containerscanning.googleapis.com ondemandscanning.googleapis.com; do
  if grep -qx "${paid}" <<<"${ENABLED}"; then
    warn "${paid} is on. Disabling it."
    gcloud services disable "${paid}" --force --quiet || warn "Disable ${paid} in the console."
  fi
done
ok "No paid scanning"

step "Artifact Registry repository '${REPO}' (private home for our images)"
if ! gcloud artifacts repositories describe "${REPO}" --location "${REGION}" >/dev/null 2>&1; then
  gcloud artifacts repositories create "${REPO}" --repository-format=docker \
    --location="${REGION}" --description="Expert Assistant workshop images"
fi
# Keep only the 2 newest images per app so storage stays inside the free 0.5 GB.
POLICY="$(mktemp)"
cat > "${POLICY}" <<'JSON'
[
  {"name": "keep-newest-2", "action": {"type": "Keep"}, "mostRecentVersions": {"keepCount": 2}},
  {"name": "delete-older",  "action": {"type": "Delete"}, "condition": {"tagState": "any", "olderThan": "1h"}}
]
JSON
gcloud artifacts repositories set-cleanup-policies "${REPO}" --location="${REGION}" \
  --policy="${POLICY}" --no-dry-run --quiet >/dev/null || warn "Cleanup policy not set (optional)"
rm -f "${POLICY}"
gcloud auth configure-docker "${AR_HOST}" --quiet >/dev/null 2>&1
ok "Registry ready: ${IMAGE_BASE}"

step "Service identities (each service runs as its own least-privilege account)"
if ! gcloud iam service-accounts describe "${RUNTIME_SA}" >/dev/null 2>&1; then
  gcloud iam service-accounts create ea-runtime --display-name="Expert Assistant API"
fi
if ! gcloud iam service-accounts describe "${WEB_SA}" >/dev/null 2>&1; then
  gcloud iam service-accounts create ea-web --display-name="Expert Assistant web (no roles)"
fi
sleep 5   # IAM is eventually consistent
ok "API runs as ${RUNTIME_SA}"
ok "Web runs as ${WEB_SA} (it needs no permissions at all)"

step "Cloud Storage bucket for uploaded documents: gs://${BUCKET}"
# Containers lose their disk when they stop, so uploads go to a bucket.
if ! gcloud storage buckets describe "gs://${BUCKET}" >/dev/null 2>&1; then
  gcloud storage buckets create "gs://${BUCKET}" --location="${REGION}" \
    --uniform-bucket-level-access --public-access-prevention --soft-delete-duration=0 \
    || die "Could not create gs://${BUCKET}." \
         "If the name is taken, pick another and use it for 01 and 03:" \
         "  BUCKET=${PROJECT_ID}-uploads-2 ./deploy/01-setup-project.sh"
fi
# Only the API identity may read/write it. Nothing in it is public.
retry gcloud storage buckets add-iam-policy-binding "gs://${BUCKET}" \
  --member="serviceAccount:${RUNTIME_SA}" --role="roles/storage.objectUser" --quiet >/dev/null \
  || die "Could not give ea-runtime access to the bucket." "Wait a minute, then run this script again."
ok "Bucket ready (private)"

printf '\n🎉 Setup done. Next: ./deploy/02-create-secrets.sh\n'
