#!/usr/bin/env bash
# ==============================================================================
# ALL-IN-ONE FROM SCRATCH DEPLOYMENT ORCHESTRATOR
# ==============================================================================
set -euo pipefail

# Allow --help without root privileges
for _arg in "$@"; do
    case "$_arg" in
        -h|--help)
            SKIP_ROOT_CHECK=true
            ;;
    esac
done

# Ensure script is executed as root/sudo
if [ "${SKIP_ROOT_CHECK:-false}" != true ] && [ "$EUID" -ne 0 ]; then
    echo "❌ Error: setup-from-scratch.sh requires root privileges."
    echo "👉 Please re-run with sudo: sudo ./setup-from-scratch.sh $@"
    exit 1
fi

SETUP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REAL_USER="${SUDO_USER:-$LOGNAME}"

WITH_HERMES=true
PROFILE_NAME="amd-tk"
SETUP_OPENCODE=false
SETUP_PROJECTS=false
SETUP_ALL_PROJECTS=false
MODULE_FLAGS=()
CUSTOM_MODEL=""
ENGINE_FLAG="--lemonade"
DOCKER_SUBNET="172.28.0.0/16"
USB_PATH=""
WEBUI_MODE_FLAG="--webui-local"
WEBUI_SUBNET=""
WEBUI_PORT=""
PROXY_PORT="13306"

show_help() {
    echo "======================================================================"
    echo "🤖 SETUP-FROM-SCRATCH.SH — All-in-One Local AI Workstation Orchestrator"
    echo "======================================================================"
    echo "Usage: sudo ./setup-from-scratch.sh [options]"
    echo ""
    echo "Options:"
    echo "  -h, --help                          Show this help message"
    echo "  --profile <name>                    Set Hermes profile to restore (default: amd-tk)"
    echo "  --without-hermes, --skip-hermes     Skip Hermes Agent restoration and CLI setup"
    echo "  --lemonade, --engine-lemonade       Use Lemonade Server Engine (Port 13305 / 8001 / 8002)"
    echo "  --vllm, --engine-vllm               Use vLLM Server Engine (Port 8000)"
    echo "  --both-engines, --dual-engine       Install BOTH Lemonade (13305) AND vLLM (8000) engines"
    echo "  --webui-local                       Bind Open WebUI to 127.0.0.1 (default, non-interactive)"
    echo "  --webui-lan <CIDR>                  Expose Open WebUI on 0.0.0.0 and allow CIDR via UFW"
    echo "  --webui-port <port>                 Custom Open WebUI host port (default: 8080 venv / 8082 Docker)"
    echo "  --setup-opencode, --with-opencode   [Opt-in] Install and configure OpenCode CLI + Proxy"
    echo "  --proxy-port <port>                 Custom OpenCode compatibility proxy port (default: 13306)"
    echo "  --setup-projects, --with-projects   [Opt-in] Clone ALL application repositories & launch Docker"
    echo "  --module <name>                     [Opt-in] Install module(s) (repeatable/comma-separated: tokenwatcher-topbar, tokenwatcher-widget, flatfox, pirates-bay, dj-mix)"
    echo "  --model <id_or_url>                 Download custom Hugging Face model ID or direct URL"
    echo "  --docker-subnet <CIDR>              Set custom Docker address pool CIDR (default: 172.28.0.0/16)"
    echo "  --usb-import <path>                 Import models offline from USB directory"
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
            PROFILE_NAME="$2"
            shift 2
            ;;
        --without-hermes|--skip-hermes)
            WITH_HERMES=false
            shift
            ;;
        --setup-opencode|--with-opencode)
            SETUP_OPENCODE=true
            shift
            ;;
        --setup-projects|--with-projects)
            SETUP_PROJECTS=true
            SETUP_ALL_PROJECTS=true
            shift
            ;;
        --module|--modules)
            MODULE_FLAGS+=("$2")
            SETUP_PROJECTS=true
            shift 2
            ;;
        --model)
            CUSTOM_MODEL="$2"
            shift 2
            ;;
        --vllm|--engine-vllm)
            ENGINE_FLAG="--vllm"
            shift
            ;;
        --lemonade|--engine-lemonade)
            ENGINE_FLAG="--lemonade"
            shift
            ;;
        --both-engines|--dual-engine|--both)
            ENGINE_FLAG="--both-engines"
            shift
            ;;
        --webui-local)
            WEBUI_MODE_FLAG="--webui-local"
            WEBUI_SUBNET=""
            shift
            ;;
        --webui-lan|--webui-subnet)
            if [ $# -lt 2 ] || [[ "$2" =~ ^- ]]; then
                echo "❌ Error: $1 requires a CIDR subnet (e.g. 192.168.1.0/24)" >&2
                exit 1
            fi
            WEBUI_MODE_FLAG="--webui-lan"
            WEBUI_SUBNET="$2"
            shift 2
            ;;
        --webui-port)
            if [ $# -lt 2 ] || [[ "$2" =~ ^- ]]; then
                echo "❌ Error: $1 requires a port number (e.g. 8080 or 8082)" >&2
                exit 1
            fi
            WEBUI_PORT="$2"
            shift 2
            ;;
        --proxy-port)
            if [ $# -lt 2 ] || [[ "$2" =~ ^- ]]; then
                echo "❌ Error: $1 requires a port number (e.g. 13306)" >&2
                exit 1
            fi
            PROXY_PORT="$2"
            shift 2
            ;;
        --docker-subnet)
            [ $# -lt 2 ] && { echo "❌ Error: Missing CIDR value for $1" >&2; exit 1; }
            DOCKER_SUBNET="$2"
            shift 2
            ;;
        --usb-import)
            [ $# -lt 2 ] && { echo "❌ Error: Missing path for $1" >&2; exit 1; }
            USB_PATH="$2"
            shift 2
            ;;
        *)
            shift
            ;;
    esac
done

echo "======================================================================"
echo "🚀 Starting Full 'From Scratch' Local AI Deployment"
echo "======================================================================"

# Step 0: HERMES FIRST (User Session Restorer)
if [ "$WITH_HERMES" = true ]; then
    echo "======================================================================"
    echo "🤖 [Step 0/6] Hermes Agent First — Restoring Profile '${PROFILE_NAME}'"
    echo "======================================================================"
    sudo -u "${REAL_USER}" bash "${SETUP_DIR}/Deploy-Hermes-Perso-data.sh" restore --profile "${PROFILE_NAME}" || true
else
    echo "ℹ️ Skipping Hermes Agent First setup (--without-hermes)."
fi

# Step 1: Execute Root System & Docker Setup
echo "======================================================================"
echo "🚀 [Step 1/6] Installing Root Infrastructure & Engines"
echo "======================================================================"
SETUP_ARGS=("${ENGINE_FLAG}" "--docker-subnet" "${DOCKER_SUBNET}" "--skip-models" "--non-interactive")
if [ "${WEBUI_MODE_FLAG}" = "--webui-lan" ]; then
    SETUP_ARGS+=("--webui-lan" "${WEBUI_SUBNET}")
else
    SETUP_ARGS+=("--webui-local")
fi
if [ -n "${WEBUI_PORT}" ]; then
    SETUP_ARGS+=("--webui-port" "${WEBUI_PORT}")
fi
if [ "$WITH_HERMES" = true ]; then
    SETUP_ARGS+=("--with-hermes")
fi

bash "${SETUP_DIR}/setup.sh" "${SETUP_ARGS[@]}"

# Step 2: Download Models (Online default or USB import)
echo "======================================================================"
echo "📥 [Step 2/6] LLM Model Download & Pre-Loading"
echo "======================================================================"
if [ -n "${USB_PATH}" ]; then
    if [ ! -d "${USB_PATH}" ]; then
        echo "❌ Error: USB import directory '${USB_PATH}' does not exist!" >&2
        exit 1
    fi
    echo "💾 Importing models offline from USB (${USB_PATH})..."
    bash "${SETUP_DIR}/backup-models.sh" import "${USB_PATH}"
else
    DOWNLOAD_ARGS=("${ENGINE_FLAG}")
    if [ -n "${CUSTOM_MODEL}" ]; then
        DOWNLOAD_ARGS+=("--model" "${CUSTOM_MODEL}")
    fi
    bash "${SETUP_DIR}/download-models.sh" "${DOWNLOAD_ARGS[@]}"
fi

# Step 3: User Session & OpenCode Setup (Opt-In)
if [ "$SETUP_OPENCODE" = true ]; then
    echo "======================================================================"
    echo "⚙️ [Step 3/6] Configuring OpenCode CLI & Proxy for User '${REAL_USER}'"
    echo "======================================================================"
    USER_ARGS=("--profile" "${PROFILE_NAME}" "--setup-opencode" "--proxy-port" "${PROXY_PORT}")
    if [ "$WITH_HERMES" = true ]; then
        USER_ARGS+=("--hermes")
    else
        USER_ARGS+=("--without-hermes")
    fi
    sudo -u "${REAL_USER}" bash "${SETUP_DIR}/setup-user.sh" "${USER_ARGS[@]}"
else
    echo "ℹ️ Skipping OpenCode CLI setup (use --setup-opencode to enable)."
fi

# Step 4 & 5: Restore Projects & Docker Containers (Opt-In; NO projects installed by default)
if [ "$SETUP_PROJECTS" = true ]; then
    echo "======================================================================"
    echo "📦 [Step 4/6] Restoring Application Repositories..."
    echo "======================================================================"
    PROJECT_ARGS=()
    NEED_DOCKER_PROJECTS=false
    if [ "$SETUP_ALL_PROJECTS" = true ] && [ ${#MODULE_FLAGS[@]} -eq 0 ]; then
        PROJECT_ARGS+=("--all")
        NEED_DOCKER_PROJECTS=true
    else
        for mf in "${MODULE_FLAGS[@]}"; do
            PROJECT_ARGS+=("--module" "${mf}")
            case ",${mf}," in
                *,flatfox,*|*,pirates-bay,*|*,piratesbay,*) NEED_DOCKER_PROJECTS=true ;;
            esac
        done
    fi
    sudo -u "${REAL_USER}" bash "${SETUP_DIR}/setup-projects.sh" "${PROJECT_ARGS[@]+"${PROJECT_ARGS[@]}"}"

    if [ "$NEED_DOCKER_PROJECTS" = true ]; then
        echo "======================================================================"
        echo "🐳 [Step 5/6] Deploying Dockerized Projects..."
        echo "======================================================================"
        bash "${SETUP_DIR}/setup-docker-projects.sh"
    else
        echo "ℹ️ Skipping Dockerized app containers (no Docker project module selected)."
    fi
else
    echo "ℹ️ Skipping Projects & Docker containers (default: no projects installed; use --setup-projects or --module <name>)."
fi

# Step 6: Diagnostic & Final Health Check
echo "======================================================================"
echo "📊 [Step 6/6] Final Diagnostic & System Health Check"
echo "======================================================================"
sudo -u "${REAL_USER}" bash "${SETUP_DIR}/localAI-check-status.sh" || true

echo "======================================================================"
echo "🎉 Full Deployment Completed Successfully!"
echo "======================================================================"
