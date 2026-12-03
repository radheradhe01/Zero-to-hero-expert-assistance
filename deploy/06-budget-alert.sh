#!/usr/bin/env bash
# Email alerts at 25/50/90/100% of the workshop credit.
# A budget ALERTS, it does not STOP spending. The real brakes are
# --min-instances 0, --max-instances and the registry cleanup policy.
set -euo pipefail
source "$(dirname "$0")/00-config.sh"

BILLING_ACCOUNT="$(gcloud billing projects describe "${PROJECT_ID}" \
                    --format='value(billingAccountName)' 2>/dev/null | sed 's|billingAccounts/||' || true)"
[[ -n "${BILLING_ACCOUNT}" ]] || die "No billing account linked to ${PROJECT_ID}." "Checkpoint 0, step 4, then run this again."
PROJECT_NUMBER="$(gcloud projects describe "${PROJECT_ID}" --format='value(projectNumber)' 2>/dev/null || true)"
[[ -n "${PROJECT_NUMBER}" ]] || die "Could not read the project number of ${PROJECT_ID}." "Check: gcloud config get-value project"
CURRENCY="$(gcloud billing accounts describe "${BILLING_ACCOUNT}" --format='value(currencyCode)' 2>/dev/null || echo USD)"

if [[ -z "${BUDGET_AMOUNT:-}" ]]; then
  case "${CURRENCY}" in
    USD) BUDGET_AMOUNT=5 ;;
    INR) BUDGET_AMOUNT=440 ;;   # roughly $5
    *)   die "Billing currency is ${CURRENCY}." "Run again with an amount, e.g.:  BUDGET_AMOUNT=5 ./deploy/06-budget-alert.sh" ;;
  esac
fi

if gcloud billing budgets list --billing-account="${BILLING_ACCOUNT}" --format='value(displayName)' 2>/dev/null \
     | grep -qx "expert-assistant-${PROJECT_ID}"; then
  ok "Budget already exists"; exit 0
fi

step "Creating budget: ${BUDGET_AMOUNT} ${CURRENCY}"
# Free-tier usage is subtracted (it costs you nothing); the coupon is NOT, so you
# see the credit being used up.
create_budget() {
  gcloud billing budgets create \
    --billing-account="${BILLING_ACCOUNT}" \
    --display-name="expert-assistant-${PROJECT_ID}" \
    --budget-amount="${BUDGET_AMOUNT}${CURRENCY}" \
    --filter-projects="projects/${PROJECT_NUMBER}" \
    "$@" \
    --threshold-rule=percent=0.25 \
    --threshold-rule=percent=0.50 \
    --threshold-rule=percent=0.90 \
    --threshold-rule=percent=1.00 \
    --threshold-rule=percent=1.00,basis=forecasted-spend
}
create_budget --credit-types-treatment=include-specified-credits --filter-credit-types=FREE_TIER,DISCOUNT \
  || create_budget --credit-types-treatment=exclude-all-credits \
  || { warn "Could not create the budget from the CLI.";
       echo "   Do it in the console: Billing → Budgets & alerts → Create budget."; exit 1; }
ok "Budget created. Alerts go to the billing account's admin email."
