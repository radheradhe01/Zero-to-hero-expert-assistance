#!/usr/bin/env bash
# Read-only audit: is this project still set up to cost (almost) nothing?
# Changes nothing. Mentors: run it on any laptop where someone is worried.
set -uo pipefail   # no -e: a failed lookup reports and moves on
source "$(dirname "$0")/00-config.sh"

PASS=0; FAIL=0
good() { ok "$*"; PASS=$((PASS+1)); }
bad()  { warn "$*"; FAIL=$((FAIL+1)); }

step "Cloud Run (want: min 0, max ≤ ${MAX_INSTANCES}, CPU only during requests)"
for svc in "${API_SERVICE}" "${WEB_SERVICE}"; do
  if ! gcloud run services describe "${svc}" --region "${REGION}" >/dev/null 2>&1; then
    echo "  ${svc}: not deployed yet"; continue
  fi
  read -r min max throttle < <(gcloud run services describe "${svc}" --region "${REGION}" --format=json | python3 -c '
import json, sys
a = json.load(sys.stdin)["spec"]["template"]["metadata"].get("annotations", {})
print(a.get("autoscaling.knative.dev/minScale", "0"),
      a.get("autoscaling.knative.dev/maxScale", "100"),
      a.get("run.googleapis.com/cpu-throttling", "true"))' 2>/dev/null || echo "? ? ?")
  [[ "${min}" == "?" ]] && { bad "${svc}: could not read its settings"; continue; }
  [[ "${min}" == "0" ]] && good "${svc}: min-instances 0" \
    || bad "${svc}: min-instances ${min} (billed while idle). Fix: gcloud run services update ${svc} --region ${REGION} --min-instances 0"
  (( max <= MAX_INSTANCES )) && good "${svc}: max-instances ${max}" \
    || bad "${svc}: max-instances ${max}. Fix: --max-instances ${MAX_INSTANCES}"
  [[ "${throttle}" != "false" ]] && good "${svc}: request-based billing" \
    || bad "${svc}: CPU always on. Fix: --cpu-throttling"
done

step "Paid scanning APIs (want: OFF)"
ENABLED="$(gcloud services list --enabled --format='value(config.name)')"
for paid in containerscanning.googleapis.com ondemandscanning.googleapis.com; do
  grep -qx "${paid}" <<<"${ENABLED}" && bad "${paid} is ON. Fix: gcloud services disable ${paid} --force" || good "${paid} off"
done

step "Artifact Registry (free up to 0.5 GB)"
if SIZE="$(gcloud artifacts repositories describe "${REPO}" --location "${REGION}" --format='value(sizeBytes)' 2>/dev/null)"; then
  MB=$(( ${SIZE:-0} / 1024 / 1024 ))
  (( MB < 450 )) && good "${REPO}: ${MB} MB" || bad "${REPO}: ${MB} MB, close to the free 0.5 GB"
else
  echo "  repository not created yet"
fi

step "Uploads bucket"
if gcloud storage buckets describe "gs://${BUCKET}" >/dev/null 2>&1; then
  PAP="$(gcloud storage buckets describe "gs://${BUCKET}" --format='value(public_access_prevention)')"
  [[ "${PAP}" == "enforced" ]] && good "gs://${BUCKET} is private" || bad "gs://${BUCKET} public access prevention is '${PAP}'"
  BYTES="$(gcloud storage du -s "gs://${BUCKET}" 2>/dev/null | awk '{print $1}')"
  good "gs://${BUCKET}: $(( ${BYTES:-0} / 1024 )) KB stored"
fi

step "Secret Manager (free: 6 active versions)"
for s in "${MONGO_SECRET}" "${JWT_SECRET}"; do
  if gcloud secrets describe "${s}" >/dev/null 2>&1; then
    N="$(gcloud secrets versions list "${s}" --filter='state=ENABLED OR state=DISABLED' --format='value(name)' | wc -l | tr -d ' ')"
    (( N <= 2 )) && good "${s}: ${N} version(s)" || bad "${s}: ${N} versions. Re-run 02-create-secrets.sh to prune."
  fi
done

step "Budget alert"
BA="$(gcloud billing projects describe "${PROJECT_ID}" --format='value(billingAccountName)' | sed 's|billingAccounts/||')"
gcloud billing budgets list --billing-account="${BA}" --format='value(displayName)' 2>/dev/null \
  | grep -qx "expert-assistant-${PROJECT_ID}" && good "budget exists" || bad "no budget yet: ./deploy/06-budget-alert.sh"

printf '\n%s passed, %s to fix\n' "${PASS}" "${FAIL}"
echo "Real spend: Console → Billing → Reports (group by SKU)."
