#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

# BACKEND_RUNTIME=gke  — Spring Boot in GKE (dash-full-cluster, namespace dash-full)
#                         Fronted by React frontend via GKE Ingress + ManagedCert
#                         Domain: react-dashboard.cascadestaffinggroup.com (not currently live)
# BACKEND_RUNTIME=cr   — Spring Boot in Cloud Run (dash-full-backend, us-central1) [currently live]
#                         Fronted by React frontend (dash-react-frontend-*.run.app)
#                         and Next.js frontend (dash-nextjs-full-frontend-*.run.app)

# ── Globals ───────────────────────────────────────────────────────────────────
_STEP="startup"
_on_exit() { local c=$?; [[ $c -ne 0 ]] && printf '\n[deploy.sh] ABORTED (exit %d) at step: %s\n' "$c" "$_STEP" >&2; }
trap _on_exit EXIT

_SKIP_DEFAULTS=0
_TARGET=""
DEPLOY_MODE=""
DEPLOY_MODE_PREFIX=""
BACKEND_RUNTIME="cr"
USE_NEON="true"
NEON_DATABASE_URL=""
GCP_PROJECT=""
GCP_REGION="us-central1"
IMAGE=""
BACKEND_URL=""
ACTIVE_ACCOUNT=""
BACKEND_PID=""
_GKE_NS=""
_DB_ORDERS="0"
_CP=0
_CF=0
_IMG_EXISTED=0
_local_running=0
_full_count=0
DEMO_SNAPSHOT_GCS_URI=""
BAKE_VM_NAME=""
BAKE_VM_NETWORK=""
BAKE_VM_SUBNET=""
BAKE_SECRET_NAME=""
S3_SOURCE_URI=""
_GCS_BASENAME=""
USE_TYPESENSE="false"
TYPESENSE_URL=""
TYPESENSE_API_KEY=""
TYPESENSE_SEARCH_KEY=""
USE_FULLTEXT="false"

# ── Load modules ──────────────────────────────────────────────────────────────
source "$ROOT_DIR/scripts/deploy/util.sh"
source "$ROOT_DIR/scripts/deploy/prompts.sh"
source "$ROOT_DIR/scripts/deploy/local.sh"
source "$ROOT_DIR/scripts/deploy/db.sh"
source "$ROOT_DIR/scripts/deploy/infra.sh"
source "$ROOT_DIR/scripts/deploy/frontend.sh"

# ── Remote orchestrator ───────────────────────────────────────────────────────

_deploy_remote() {
  _check_adc
  _deploy_pulumi
  _setup_db_post_pulumi

  _resolve_snapshot_vars
  _check_db_row_count
  _seed_db
  [[ "$USE_NEON" == "true" ]] && _neon_premigrate_heavy
  [[ "$USE_NEON" == "true" && "${_DB_ORDERS:-0}" -gt 0 ]] && _backfill_daily_summary
  [[ "$USE_NEON" == "true" && "${_DB_ORDERS:-0}" -gt 0 ]] && _save_snapshot_to_gcs
  _sync_daily_order_count
  _seed_typesense

  if [[ "$BACKEND_RUNTIME" == "gke" ]]; then
    _deploy_gke
  else
    BACKEND_URL=$(cd "$ROOT_DIR/infra" && pulumi stack output backendUrl 2>/dev/null || true)
  fi

  _STEP="post-deploy"
  _patch_frontend_backend_url
  _save_env_file

  printf '\nBackend URL: %s\n' "$BACKEND_URL"

  _update_readme
  _deploy_frontend_inline

  printf '\nRemember to tear down when finished:\n  ./scripts/infra-down.sh\n'

  _post_deploy_checks
  _warn_neon_storage
}

# ══════════════════════════════════════════════════════════════════════════════
# Main
# ══════════════════════════════════════════════════════════════════════════════

_run_preflight
_prompt_defaults_check

if (( _SKIP_DEFAULTS == 2 )); then
  :
elif (( _SKIP_DEFAULTS == 1 )); then
  _prompt_database_backend
else
  _prompt_menu
  _prompt_database_backend
  _prompt_typesense
  _prompt_fulltext
fi

_save_user_inputs
_print_cost_summary

[[ "$_TARGET" == "local" ]] && _deploy_local

_check_gcloud
_resolve_gcp_config
_preflight_db
_resolve_image

_deploy_remote
