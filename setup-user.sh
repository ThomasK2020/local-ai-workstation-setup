#!/usr/bin/env bash
# ==============================================================================
# USER SESSION SETUP SCRIPT (Hermes Agent & OpenCode Configuration)
# ==============================================================================
# Usage:
#   bash setup-user.sh [--profile amd-tk] [--with-hermes] [--reset-demo] [--with-gemini] [--skip-opencode]
# ==============================================================================
set -euo pipefail

# If executed via sudo, re-run as non-root user ($SUDO_USER) so files land in user home
if [ "${EUID}" -eq 0 ] && [ -n "${SUDO_USER:-}" ] && [ "${SUDO_USER}" != "root" ]; then
    echo "⚠️ setup-user.sh should run as non-root user. Switching execution to user '${SUDO_USER}'..."
    exec sudo -u "${SUDO_USER}" bash "$0" "$@"
fi

SETUP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEMO_MODE=true
RESET_DEMO=false
ASK_GEMINI=false
INSTALL_OPENCODE=false
CONFIGURE_HERMES=true
PROFILE_NAME="amd-tk"
PROXY_PORT="13306"

show_help() {
    echo "======================================================================"
    echo "🤖 SETUP-USER.SH — User Session & OpenCode Configuration"
    echo "======================================================================"
    echo "Usage: bash setup-user.sh [options]"
    echo ""
    echo "Options:"
    echo "  -h, --help                          Show this help message"
    echo "  --profile <name>                    Set Hermes profile to configure (default: amd-tk)"
    echo "  --without-hermes, --skip-hermes     Skip Hermes profile configuration"
    echo "  --setup-opencode, --with-opencode   Install & configure OpenCode CLI + Proxy (:13306)"
    echo "  --proxy-port <port>                 OpenCode compatibility proxy port (default: 13306)"
    echo "  --with-gemini                       Interactively prompt for Gemini API Key (Hermes only)"
    echo "  --reset-demo, --force-demo          Backup existing state.db & reset demo profile config"
    echo ""
    exit 0
}

# Parse CLI arguments
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            show_help
            ;;
        --profile|-p)
            [ $# -lt 2 ] && { echo "❌ Error: Missing profile name for $1" >&2; exit 1; }
            PROFILE_NAME="$2"
            shift 2
            ;;
        --hermes|--with-hermes)
            CONFIGURE_HERMES=true
            shift
            ;;
        --without-hermes|--skip-hermes)
            CONFIGURE_HERMES=false
            shift
            ;;
        --setup-opencode|--with-opencode)
            INSTALL_OPENCODE=true
            shift
            ;;
        --skip-opencode|--without-opencode)
            INSTALL_OPENCODE=false
            shift
            ;;
        --proxy-port)
            [ $# -lt 2 ] && { echo "❌ Error: Missing port value for $1" >&2; exit 1; }
            PROXY_PORT="$2"
            shift 2
            ;;
        --demo-profile|--demo-user)
            DEMO_MODE=true
            shift
            ;;
        --reset-demo|--force-demo)
            DEMO_MODE=true
            RESET_DEMO=true
            shift
            ;;
        --with-gemini)
            ASK_GEMINI=true
            shift
            ;;
        *)
            shift
            ;;
    esac
done

# Ensure ~/.local/bin is in PATH and imported into systemd user session for Desktop GUI
mkdir -p ~/.local/bin
export PATH="${HOME}/.local/bin:${PATH}"
systemctl --user import-environment PATH 2>/dev/null || true

HERMES_ROOT="${HOME}/.hermes"
PROFILE_DIR="${HERMES_ROOT}/profiles/${PROFILE_NAME}"

if [ "$CONFIGURE_HERMES" = true ]; then
    echo "⚙️ [1/3] Registering & Configuring Hermes Agent profile '${PROFILE_NAME}'..."
    if command -v hermes &>/dev/null; then
        hermes profile create "${PROFILE_NAME}" 2>/dev/null || hermes profile use "${PROFILE_NAME}" 2>/dev/null || hermes profile switch "${PROFILE_NAME}" 2>/dev/null || true
    fi
    mkdir -p "${HERMES_ROOT}" "${PROFILE_DIR}" "${PROFILE_DIR}/memories" "${PROFILE_DIR}/skills"

    # Handle reset/backup of previous state.db if --reset-demo is specified
    if [ "$RESET_DEMO" = true ] && [ -f "${PROFILE_DIR}/state.db" ]; then
        TIMESTAMP=$(date '+%Y%m%d_%H%M%S')
        echo "⚠️ Resetting chat history: backing up ${PROFILE_DIR}/state.db -> state.db.bak.${TIMESTAMP}"
        mv "${PROFILE_DIR}/state.db" "${PROFILE_DIR}/state.db.bak.${TIMESTAMP}"
    fi

    # Optional Gemini API Key strictly reserved for Hermes Agent
    GEMINI_KEY=""
    UPDATE_ENV=false
    if [ "$ASK_GEMINI" = true ]; then
        echo ""
        echo "----------------------------------------------------------------------"
        echo "🔑 Gemini API Key Setup (Optional - STRICTLY reserved for Hermes Agent)"
        echo "   Note: Open WebUI runs 100% locally and NEVER uses or receives"
        echo "   this Gemini API Key."
        echo "----------------------------------------------------------------------"
        read -rp "Do you want to configure a Gemini API Key for Hermes on THIS machine? (y/n): " USE_GEMINI

        if [[ "$USE_GEMINI" =~ ^[Yy]$ ]]; then
            read -rsp "Enter your Gemini API Key: " GEMINI_KEY
            echo ""
            UPDATE_ENV=true
        fi
    fi

    # Preserve existing restored .env (e.g. from Step 0 Deploy-Hermes-Perso-data.sh) unless explicitly updated or missing
    if [ "$UPDATE_ENV" = true ] || [ ! -s "${PROFILE_DIR}/.env" ]; then
        cat <<EOF > "${PROFILE_DIR}/.env"
GEMINI_API_KEY=${GEMINI_KEY}
OBSIDIAN_VAULT_PATH=${HOME}/Documents/ThomasKRemoteVault
EOF
        chmod 600 "${PROFILE_DIR}/.env"
    else
        chmod 600 "${PROFILE_DIR}/.env" 2>/dev/null || true
        echo "ℹ️ Preserving existing ${PROFILE_DIR}/.env (restored or pre-configured)."
    fi

    if [ "$UPDATE_ENV" = true ] || [ ! -s "${HERMES_ROOT}/.env" ]; then
        cat <<EOF > "${HERMES_ROOT}/.env"
GEMINI_API_KEY=${GEMINI_KEY}
OBSIDIAN_VAULT_PATH=${HOME}/Documents/ThomasKRemoteVault
EOF
        chmod 600 "${HERMES_ROOT}/.env"
    else
        chmod 600 "${HERMES_ROOT}/.env" 2>/dev/null || true
    fi

    # Deploy default config.yaml only if missing or --reset-demo requested
    HERMES_TEMPLATE_CFG="${SETUP_DIR}/configs/hermes/config.yaml"
    if [ -f "${SETUP_DIR}/configs/hermes/profiles/${PROFILE_NAME}/config.yaml" ]; then
        HERMES_TEMPLATE_CFG="${SETUP_DIR}/configs/hermes/profiles/${PROFILE_NAME}/config.yaml"
    fi
    if [ -f "${HERMES_TEMPLATE_CFG}" ]; then
        if [ "$RESET_DEMO" = true ] || [ ! -s "${PROFILE_DIR}/config.yaml" ]; then
            cp "${HERMES_TEMPLATE_CFG}" "${PROFILE_DIR}/config.yaml"
        fi
        if [ "$RESET_DEMO" = true ] || [ ! -s "${HERMES_ROOT}/config.yaml" ]; then
            cp "${HERMES_TEMPLATE_CFG}" "${HERMES_ROOT}/config.yaml"
        fi
    fi

    # Create profile memory document only if missing or --reset-demo requested
    if [ "$RESET_DEMO" = true ] || [ ! -s "${PROFILE_DIR}/memories/USER.md" ]; then
        cat <<EOF > "${PROFILE_DIR}/memories/USER.md"
# USER PROFILE — ${PROFILE_NAME}
- Profile: ${PROFILE_NAME}
- Preferred Mode: 100% Local Inference (Lemonade / vLLM)
- Interface: Open WebUI (port 8080) & Hermes Agent / OpenCode CLI
EOF
    else
        echo "ℹ️ Preserving existing ${PROFILE_DIR}/memories/USER.md."
    fi

    # Copy shared technical skills if available
    if [ -d "${SETUP_DIR}/configs/hermes/skills" ]; then
        rsync -av "${SETUP_DIR}/configs/hermes/skills/" "${PROFILE_DIR}/skills/" 2>/dev/null || true
    fi

    # Set active profile
    echo "${PROFILE_NAME}" > "${HERMES_ROOT}/active_profile"

    # Hermes Agent Log Cleanup (Keep logs <= 30 days)
    find "${HERMES_ROOT}" -type f -name "*.log" -mtime +30 -delete 2>/dev/null || true

    # Fix permissions and install Desktop UI workspace dependencies if system Hermes is present
    if [ -d "/usr/local/lib/hermes-agent" ]; then
        echo "📦 Configuring Hermes Desktop UI workspace permissions & dependencies..."
        sudo chown -R "${USER}:${USER}" /usr/local/lib/hermes-agent 2>/dev/null || true
        chmod -R 775 /usr/local/lib/hermes-agent 2>/dev/null || true
        (cd /usr/local/lib/hermes-agent && npm ci) 2>/dev/null || true
        echo "✅ Hermes Desktop UI dependencies ready!"
    fi
fi

if [ "$INSTALL_OPENCODE" = true ]; then
    echo "🤖 [2/3] Installing OpenCode CLI..."
    if ! command -v opencode &>/dev/null; then
        npm install -g --allow-scripts=opencode-ai opencode-ai || curl -fsSL https://opencode.ai/install.sh | bash || true
        mkdir -p "${HOME}/.local/bin"
        [ -n "$(command -v opencode 2>/dev/null)" ] && ln -sf "$(command -v opencode)" "${HOME}/.local/bin/opencode" || true
    else
        echo "✅ OpenCode CLI already installed ($(opencode --version 2>/dev/null || echo 'present'))"
    fi

    # Detect engine topology: deploy Lemonade compatibility proxy (:13306) unless running vLLM-only
    VLLM_ACTIVE=false
    LEMONADE_ACTIVE=false
    if curl -s http://127.0.0.1:8000/v1/models >/dev/null 2>&1 || systemctl is-active --quiet vllm.service 2>/dev/null; then
        VLLM_ACTIVE=true
    fi
    if curl -s http://127.0.0.1:13305/v1/models >/dev/null 2>&1 || systemctl is-active --quiet snap.lemonade-server.daemon.service 2>/dev/null || command -v lemonade &>/dev/null; then
        LEMONADE_ACTIVE=true
    fi

    mkdir -p "${HOME}/.config/opencode" "${HOME}/.local/bin" "${HOME}/.config/systemd/user"

    if [ "${VLLM_ACTIVE}" = true ] && [ "${LEMONADE_ACTIVE}" = false ]; then
        OPENCODE_BASE_URL="http://127.0.0.1:8000/v1"
        OPENCODE_API_KEY="vllm"
        echo "⚙️ OpenCode configured for vLLM Server on port 8000"
    else
        OPENCODE_BASE_URL="http://127.0.0.1:${PROXY_PORT}/v1"
        OPENCODE_API_KEY="lemonade"
        if [ -f "${SETUP_DIR}/configs/opencode/lemonade-opencode-proxy.py" ]; then
            cp "${SETUP_DIR}/configs/opencode/lemonade-opencode-proxy.py" "${HOME}/.local/bin/lemonade-opencode-proxy.py"
            chmod +x "${HOME}/.local/bin/lemonade-opencode-proxy.py"
            cat <<EOF > "${HOME}/.config/systemd/user/lemonade-opencode-proxy.service"
[Unit]
Description=Lemonade to OpenCode Compatibility Proxy (Port ${PROXY_PORT})
After=network.target

[Service]
Type=simple
Environment=OPENCODE_PROXY_PORT=${PROXY_PORT}
ExecStart=/usr/bin/python3 %h/.local/bin/lemonade-opencode-proxy.py
Restart=always
RestartSec=3

[Install]
WantedBy=default.target
EOF
            systemctl --user daemon-reload 2>/dev/null || true
            systemctl --user enable --now lemonade-opencode-proxy.service 2>/dev/null || true
            systemctl --user restart lemonade-opencode-proxy.service 2>/dev/null || true
            echo "✅ Lemonade OpenCode Compatibility Proxy deployed & active on 127.0.0.1:${PROXY_PORT}"
        else
            OPENCODE_BASE_URL="http://127.0.0.1:13305/v1"
            echo "⚠️ Proxy script missing in configs/opencode; falling back to direct Lemonade port 13305"
        fi
    fi

    # Deploy unified opencode.json & config.json with full multi-model tool_call metadata
    OPENCODE_TEMPLATE="${SETUP_DIR}/configs/opencode/opencode.json"
    if [ -f "${OPENCODE_TEMPLATE}" ]; then
        /usr/bin/python3 - "${OPENCODE_TEMPLATE}" "${HOME}/.config/opencode/opencode.json" "${OPENCODE_BASE_URL}" "${OPENCODE_API_KEY}" <<'PYEOF'
import json
import sys

src_path, dst_path, base_url, api_key = sys.argv[1:5]
with open(src_path, "r", encoding="utf-8") as f:
    cfg = json.load(f)

prov = cfg.setdefault("provider", {}).setdefault("lemonade", {})
prov["npm"] = "@ai-sdk/openai-compatible"
opts = prov.setdefault("options", {})
opts["baseURL"] = base_url
opts["apiKey"] = api_key

with open(dst_path, "w", encoding="utf-8") as f:
    json.dump(cfg, f, indent=2)
    f.write("\n")
PYEOF
    else
        cat <<EOF > "${HOME}/.config/opencode/opencode.json"
{
  "\$schema": "https://opencode.ai/config.json",
  "provider": {
    "lemonade": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "Lemonade Local",
      "options": {
        "baseURL": "${OPENCODE_BASE_URL}",
        "apiKey": "${OPENCODE_API_KEY}"
      },
      "models": {
        "Qwen3-Coder-30B-A3B-Instruct-GGUF": {
          "name": "Qwen3-Coder-30B-A3B-Instruct-GGUF",
          "tool_call": true,
          "temperature": true,
          "limit": {
            "context": 65536,
            "output": 8192
          }
        }
      }
    }
  },
  "model": "lemonade/Qwen3-Coder-30B-A3B-Instruct-GGUF"
}
EOF
    fi
    cp "${HOME}/.config/opencode/opencode.json" "${HOME}/.config/opencode/config.json"
else
    echo "ℹ️ Skipping OpenCode CLI installation & configuration (--skip-opencode)."
fi

echo "✅ [3/3] User session setup completed successfully for profile '${PROFILE_NAME}'!"
