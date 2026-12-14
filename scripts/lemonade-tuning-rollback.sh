#!/usr/bin/env bash
# Rollback helper for Lemonade llama.cpp Vulkan tuning, power profile, and swappiness.
set -euo pipefail

BACKUP_JSON="${HOME}/.config/lemonade/config.json.bak-20261209"
TARGET_JSON="${HOME}/.config/lemonade/config.json"

ORIG_CTX="65536"
ORIG_ARGS="-fa on -b 512 -ub 128 --cache-reuse 256 -ctk q8_0 -ctv q8_0"
ORIG_VK_ARGS="-fa on -b 512 -ub 128 --cache-reuse 256 -ctk q8_0 -ctv q8_0 --temp 0.2 --repeat-penalty 1.0"

RELOAD_MODEL=false
FULL_SYSTEM=false

usage() {
  cat <<'EOF'
Usage: lemonade-tuning-rollback.sh [OPTIONS]

Restore previous Lemonade llama.cpp batch parameters (-b 512 -ub 128).

Options:
  --reload    Unload and reload the currently loaded Lemonade LLM immediately
  --full      Also restore power profile (balanced) and vm.swappiness (60)
  -h, --help  Show this help message and exit

Examples:
  lemonade-tuning-rollback.sh
  lemonade-tuning-rollback.sh --reload
  lemonade-tuning-rollback.sh --reload --full
EOF
}

for arg in "$@"; do
  case "${arg}" in
    --reload) RELOAD_MODEL=true ;;
    --full) FULL_SYSTEM=true ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: ${arg}" >&2; usage >&2; exit 1 ;;
  esac
done

# 1. Restore user-level config.json backup
if [ -f "${BACKUP_JSON}" ]; then
  cp -p "${BACKUP_JSON}" "${TARGET_JSON}"
fi

# 2. Restore live Lemonade server configuration on :13305
lemonade config set \
  "ctx_size=${ORIG_CTX}" \
  "llamacpp.args=${ORIG_ARGS}" \
  "llamacpp.vulkan_args=${ORIG_VK_ARGS}"

echo "[OK] Lemonade config restored to -b 512 -ub 128 (ctx_size=${ORIG_CTX})."

# 3. Optionally reload currently active LLM
if [ "${RELOAD_MODEL}" = true ]; then
  ACTIVE_MODEL="$(curl -sf http://127.0.0.1:13305/api/v1/health | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("model_loaded") or "")' 2>/dev/null || true)"
  if [ -n "${ACTIVE_MODEL}" ]; then
    echo "[INFO] Reloading active model: ${ACTIVE_MODEL}..."
    lemonade unload "${ACTIVE_MODEL}" || lemonade unload
    lemonade load "${ACTIVE_MODEL}"
    echo "[OK] Model ${ACTIVE_MODEL} reloaded with rollback flags."
  else
    echo "[INFO] No active model currently loaded; next load will use rollback flags."
  fi
fi

# 4. Optionally restore system power profile and swappiness
if [ "${FULL_SYSTEM}" = true ]; then
  if command -v powerprofilesctl >/dev/null 2>&1; then
    powerprofilesctl set balanced
    echo "[OK] Power profile restored to balanced."
  fi
  if command -v pkexec >/dev/null 2>&1; then
    pkexec sh -c 'rm -f /etc/sysctl.d/99-ai-swappiness.conf && sysctl -w vm.swappiness=60'
    echo "[OK] vm.swappiness restored to 60."
  else
    sudo sh -c 'rm -f /etc/sysctl.d/99-ai-swappiness.conf && sysctl -w vm.swappiness=60'
    echo "[OK] vm.swappiness restored to 60."
  fi
fi
