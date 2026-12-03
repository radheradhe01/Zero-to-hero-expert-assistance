#!/usr/bin/env bash
# Store the two secrets the API needs in Secret Manager, readable ONLY by the API:
#   mongodb-uri     your MongoDB Atlas connection string (you paste it, hidden)
#   jwt-secret-key  random key that signs login tokens (generated for you)
# Nothing is echoed, written to disk or committed to git.
#
# Re-run any time to replace the Atlas string. ROTATE_JWT=1 also makes a new
# signing key (this logs everyone out).
set -euo pipefail
source "$(dirname "$0")/00-config.sh"

# put_secret <name> : reads the value from stdin
put_secret() {
  local name="$1"
  if gcloud secrets describe "${name}" >/dev/null 2>&1; then
    gcloud secrets versions add "${name}" --data-file=- >/dev/null
    # Free tier = 6 active versions. Destroy everything but the newest.
    local v
    for v in $(gcloud secrets versions list "${name}" --filter='state=ENABLED' \
                 --sort-by='~createTime' --format='value(name)' | tail -n +2); do
      gcloud secrets versions destroy "${v##*/}" --secret="${name}" --quiet >/dev/null
    done
  else
    gcloud secrets create "${name}" --replication-policy=automatic --data-file=- >/dev/null
  fi
  retry gcloud secrets add-iam-policy-binding "${name}" \
    --member="serviceAccount:${RUNTIME_SA}" \
    --role="roles/secretmanager.secretAccessor" --quiet >/dev/null \
    || die "Could not let ea-runtime read '${name}'." \
           "Run ./deploy/01-setup-project.sh first (it creates ea-runtime), then this script again."
}

# test_atlas: connect to Atlas from Cloud Shell with the pasted string, so a
# wrong password or a blocked network shows up now, not 4 minutes into the deploy.
# Prints OK, AUTH, NETWORK, BADURI or OTHER:<error>. SKIP_DB_TEST=1 skips it.
test_atlas() {
  local venv="${TMPDIR:-/tmp}/ea-atlas-check"
  if [[ ! -x "${venv}/bin/python" ]]; then
    python3 -m venv "${venv}" >/dev/null 2>&1 && "${venv}/bin/pip" install -q pymongo >/dev/null 2>&1 \
      || { rm -rf "${venv}"; echo SKIPPED; return; }
  fi
  MONGO_URI_TEST="${MONGO_URI}" "${venv}/bin/python" - <<'PYCODE' 2>/dev/null || echo "OTHER:python"
import os
from pymongo import MongoClient
from pymongo.errors import ConfigurationError, InvalidURI, OperationFailure, ServerSelectionTimeoutError
try:
    MongoClient(os.environ["MONGO_URI_TEST"], serverSelectionTimeoutMS=10000).admin.command("ping")
    print("OK")
except OperationFailure as e:
    print("AUTH" if e.code == 18 or "auth" in str(e).lower() else "OTHER:" + type(e).__name__)
except ServerSelectionTimeoutError:
    print("NETWORK")
except (ConfigurationError, InvalidURI):
    print("BADURI")
except Exception as e:
    print("OTHER:" + type(e).__name__)
PYCODE
}

step "MongoDB Atlas connection string"
echo "Atlas → your cluster → Connect → Drivers → copy the string, with <db_password> replaced."
echo "It looks like: mongodb+srv://USER:PASSWORD@cluster0.xxxxx.mongodb.net/?retryWrites=true&w=majority"
read -rsp "Paste it (input is hidden): " MONGO_URI; echo
MONGO_URI="${MONGO_URI//[[:space:]]/}"
[[ -n "${MONGO_URI}" ]] || die "Nothing was pasted." "Run the script again and paste with Ctrl+V (or right-click → Paste)."
[[ "${MONGO_URI}" == mongodb* ]] || die "That doesn't start with mongodb+srv://" "Copy it again from Atlas → Connect → Drivers."
[[ "${MONGO_URI}" != *"<"* && "${MONGO_URI}" != *">"* ]] \
  || die "It still contains <...>." "Replace <db_password>, including the < and >, with your database user's password."

if [[ "${SKIP_DB_TEST:-0}" != "1" ]]; then
  step "Testing the connection to Atlas from here (about 10 s)"
  RESULT="$(test_atlas)"
  case "${RESULT}" in
    OK)      ok "Connected to Atlas: user, password and network access are right" ;;
    AUTH)    die "Atlas rejected the username or password." \
               "Atlas → Database Access → eaadmin → Edit → Autogenerate a new password → Update User." \
               "Then run this script again with the new string. (Nothing was stored.)" ;;
    NETWORK) die "Atlas did not answer: its network access list blocks Cloud Shell and Cloud Run." \
               "Atlas → Security → Network Access → Add IP Address → Allow access from anywhere (0.0.0.0/0)." \
               "Wait until it says Active (and the cluster is Active), then run this script again. (Nothing was stored.)" ;;
    BADURI)  die "That connection string is not valid." \
               "Copy it again from Atlas → Connect → Drivers, then run this script again. (Nothing was stored.)" ;;
    SKIPPED) warn "Could not run the connection test here; storing the string without testing it." ;;
    *)       warn "Connection test gave an unexpected result (${RESULT#OTHER:}); storing the string anyway." ;;
  esac
fi
printf '%s' "${MONGO_URI}" | put_secret "${MONGO_SECRET}"
unset MONGO_URI
ok "Stored '${MONGO_SECRET}'"

step "Login token signing key"
if gcloud secrets describe "${JWT_SECRET}" >/dev/null 2>&1 && [[ "${ROTATE_JWT:-0}" != "1" ]]; then
  ok "'${JWT_SECRET}' already exists, keeping it (ROTATE_JWT=1 to replace)"
else
  openssl rand -hex 32 | tr -d '\n' | put_secret "${JWT_SECRET}"
  ok "Generated and stored '${JWT_SECRET}' (you never need to see it)"
fi

printf '\nNext: ./deploy/03-deploy-api.sh\n'
