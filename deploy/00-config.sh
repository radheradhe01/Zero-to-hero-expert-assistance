#!/usr/bin/env bash
# shellcheck disable=SC2034  # variables here are used by the scripts that source this file
# Shared settings for every deploy script. Each script loads this file.
# Override any value for one command, e.g.:  REGION=us-central1 ./deploy/03-deploy-api.sh

PROJECT_ID="${PROJECT_ID:-$(gcloud config get-value project 2>/dev/null || true)}"
REGION="${REGION:-asia-south1}"                  # Mumbai
REPO="${REPO:-expert-assistant}"                 # Artifact Registry repository
API_SERVICE="${API_SERVICE:-ea-api}"             # Cloud Run service: FastAPI
WEB_SERVICE="${WEB_SERVICE:-ea-web}"             # Cloud Run service: Next.js
MONGO_SECRET="${MONGO_SECRET:-mongodb-uri}"      # Secret Manager: Atlas connection string
JWT_SECRET="${JWT_SECRET:-jwt-secret-key}"       # Secret Manager: login token signing key
MAX_INSTANCES="${MAX_INSTANCES:-2}"              # hard cap on scale-out = cost guard-rail

if [[ -z "${PROJECT_ID}" || "${PROJECT_ID}" == "(unset)" ]]; then
  echo "❌ No project selected. Run:  gcloud config set project YOUR_PROJECT_ID" >&2
  exit 1
fi

BUCKET="${BUCKET:-${PROJECT_ID}-ea-uploads}"     # Cloud Storage: uploaded documents
RUNTIME_SA="ea-runtime@${PROJECT_ID}.iam.gserviceaccount.com"   # API identity
WEB_SA="ea-web@${PROJECT_ID}.iam.gserviceaccount.com"           # web identity (no roles)
AR_HOST="${REGION}-docker.pkg.dev"
IMAGE_BASE="${AR_HOST}/${PROJECT_ID}/${REPO}"
TAG="${TAG:-$(git rev-parse --short HEAD 2>/dev/null || echo manual)-$(date +%H%M%S)}"
APP_UID=10001   # must match the user in backend/Dockerfile

step() { printf '\n\033[1;34m▶ %s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m✔ %s\033[0m\n' "$*"; }
warn() { printf '\033[1;33m⚠ %s\033[0m\n' "$*"; }
die()  { printf '\033[1;31m❌ %s\033[0m\n' "$1" >&2; shift; local l; for l in "$@"; do printf '   %s\n' "$l" >&2; done; exit 1; }

# retry <command...>: IAM changes take up to a minute to be seen everywhere,
# so a grant to a just-created service account can fail at first.
retry() {
  local n
  for n in 1 2 3 4 5 6; do
    "$@" && return 0
    [[ $n -lt 6 ]] && { warn "Not ready yet (attempt ${n}/6). Retrying in 10 s..." >&2; sleep 10; }
  done
  return 1
}

# build_and_push <context-dir> <image> [KEY=VALUE build args...]
# Uses Docker when it works (Cloud Shell), otherwise Cloud Build.
build_and_push() {
  local context="$1" image="$2"; shift 2
  local args=() a
  for a in "$@"; do args+=(--build-arg "$a"); done
  if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    step "Building ${image##*/} with Docker"
    docker build ${args[@]+"${args[@]}"} -t "${image}" "${context}"
    step "Pushing to Artifact Registry"
    gcloud auth configure-docker "${AR_HOST}" --quiet >/dev/null 2>&1 || true
    docker push "${image}" || die "Could not push the image." \
      "Run ./deploy/01-setup-project.sh (it creates the registry), then this script again."
  else
    warn "Docker not available here: building with Cloud Build instead"
    local cfg; cfg="$(mktemp)"
    {
      echo "steps:"
      echo "- name: gcr.io/cloud-builders/docker"
      printf '  args: ["build"'
      for a in "$@"; do printf ', "--build-arg", "%s"' "$a"; done
      printf ', "-t", "%s", "."]\n' "${image}"
      echo "images: [\"${image}\"]"
    } > "${cfg}"
    gcloud builds submit "${context}" --config "${cfg}" --region "${REGION}" --quiet
    rm -f "${cfg}"
  fi
}

service_url() {
  gcloud run services describe "$1" --region "${REGION}" --format='value(status.url)' 2>/dev/null || true
}
