#!/usr/bin/env bash
# End-to-end check through the PUBLIC web URL, exactly like a browser:
# register → cookie → me → task → note → event → upload → list → logout.
# Creates one throwaway user (smoke-<time>@example.com) in your database.
set -euo pipefail
source "$(dirname "$0")/00-config.sh"

BASE="${BASE:-$(service_url "${WEB_SERVICE}")}"
[[ -n "${BASE}" ]] || die "The website is not deployed yet." "Run ./deploy/04-deploy-web.sh first."

JAR="$(mktemp)"; FILE="$(mktemp)"; BODY="$(mktemp)"; trap 'rm -f "${JAR}" "${FILE}" "${BODY}"' EXIT
EMAIL="smoke-$(date +%s)@example.com"
PASS="$(openssl rand -hex 12)"
PASSED=0
check() {   # check <label> <expected-http-code> <curl args...>
  local label="$1" want="$2"; shift 2
  local got; got="$(curl -sS -m 60 -o "${BODY}" -w '%{http_code}' -b "${JAR}" -c "${JAR}" "$@" || true)"
  if [[ "${got}" == "${want}" ]]; then ok "${label} (${got})"; PASSED=$((PASSED+1))
  else
    echo "❌ ${label}: expected ${want}, got ${got}"
    printf '   Server said: %s\n' "$(head -c 300 "${BODY}" 2>/dev/null)"
    echo "   500/502/503 → run ./deploy/03-deploy-api.sh (it explains API problems)."
    exit 1
  fi
}

step "Testing ${BASE}"
check "Website loads"              200 "${BASE}/"
check "API health via website"     200 "${BASE}/api/health"
check "Not logged in → refused"    401 "${BASE}/api/tasks"
check "Register a user"            201 -X POST "${BASE}/api/auth/register" -H 'Content-Type: application/json' \
      -d "{\"full_name\":\"Smoke Test\",\"email\":\"${EMAIL}\",\"password\":\"${PASS}\"}"
check "Login cookie works (/me)"   200 "${BASE}/api/auth/me"
check "Create a task"              201 -X POST "${BASE}/api/tasks" -H 'Content-Type: application/json' -d '{"title":"Smoke task","priority":"high"}'
check "Create a note"              201 -X POST "${BASE}/api/notes" -H 'Content-Type: application/json' -d '{"title":"Smoke note","content":"Cloud Run scales to zero."}'
check "Create an event"            201 -X POST "${BASE}/api/events" -H 'Content-Type: application/json' -d '{"title":"Smoke event","starts_at":"2030-01-01T10:00"}'
printf 'Uploaded by the smoke test.\n' > "${FILE}"
check "Upload a document"          201 -F "file=@${FILE};filename=smoke.txt;type=text/plain" "${BASE}/api/documents/upload"
check "List documents"             200 "${BASE}/api/documents"
check "Logout"                     200 -X POST "${BASE}/api/auth/logout"
check "Logged out → refused"       401 "${BASE}/api/auth/me"

printf '\n🎉 %s checks passed. Your app works end to end at %s.\n' "${PASSED}" "${BASE}"
