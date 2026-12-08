#!/usr/bin/env bash
# ==============================================================================
# AUTOMATED WORKSTATION & SERVER SETUP SCRIPT (HP Z2 Mini & HP Z6 Server)
# ==============================================================================
# Usage:
#   sudo ./setup.sh [--with-hermes]
#
# Options:
#   --with-hermes | -hermes-setup   Optionally install Hermes Agent during setup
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
    echo "❌ Error: setup.sh requires root privileges to install system packages and Docker."
    echo "👉 Please re-run with sudo: sudo ./setup.sh $@"
    exit 1
fi

INSTALL_HERMES=false
SKIP_MODELS=false
NON_INTERACTIVE=false
DOCKER_SUBNET_POOL="172.28.0.0/16"
REPO_URL="https://github.com/ThomasK2020/local-ai-workstation-setup.git"
SETUP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ENGINE_CHOICE=""
NET_CHOICE=""
ALLOWED_SUBNET=""
WEBUI_PORT=""

show_help() {
    echo "======================================================================"
    echo "🤖 SETUP.SH — System Infrastructure & Docker Installer"
    echo "======================================================================"
    echo "Usage: sudo ./setup.sh [options]"
    echo ""
    echo "Options:"
    echo "  -h, --help                     Show this help message"
    echo "  --lemonade, --engine-lemonade  Install Lemonade Engine (APU AMD Strix Halo / Vulkan)"
    echo "  --vllm, --engine-vllm          Install vLLM Engine (Multi-GPU Server)"
    echo "  --both-engines, --dual-engine  Install BOTH Lemonade (13305) AND vLLM (8000) engines"
    echo "  --docker-subnet <CIDR>         Set custom Docker address pool CIDR (default: 172.28.0.0/16)"
    echo "  --webui-local                  Bind Open WebUI strictly to 127.0.0.1 (no prompt)"
    echo "  --webui-lan <CIDR>             Expose Open WebUI on 0.0.0.0 and allow CIDR via UFW"
    echo "  --webui-port <port>            Custom Open WebUI host port (default: 8080 venv / 8082 Docker)"
    echo "  --skip-models                  Skip LLM model downloads in Step 7/8 (delegated to orchestrator)"
    echo "  -y, --yes, --non-interactive   Run non-interactively using safe defaults (Lemonade + 127.0.0.1)"
    echo "  --with-hermes, --hermes-setup  Install Hermes Agent non-interactively"
    echo ""
    exit 0
}

# Parse CLI parameters
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            show_help
            ;;
        --vllm|--engine-vllm)
            ENGINE_CHOICE="2"
            shift
            ;;
        --lemonade|--engine-lemonade)
            ENGINE_CHOICE="1"
            shift
            ;;
        --both-engines|--dual-engine|--both)
            ENGINE_CHOICE="3"
            shift
            ;;
        --docker-subnet)
            [ $# -lt 2 ] && { echo "❌ Error: Missing CIDR value for $1" >&2; exit 1; }
            DOCKER_SUBNET_POOL="$2"
            shift 2
            ;;
        --webui-local)
            NET_CHOICE="1"
            shift
            ;;
        --webui-lan|--webui-subnet)
            NET_CHOICE="2"
            if [ $# -ge 2 ] && [[ ! "$2" =~ ^- ]]; then
                ALLOWED_SUBNET="$2"
                shift 2
            else
                shift
            fi
            ;;
        --webui-port)
            [ $# -lt 2 ] && { echo "❌ Error: Missing port value for $1" >&2; exit 1; }
            WEBUI_PORT="$2"
            shift 2
            ;;
        --skip-models|--no-download-models)
            SKIP_MODELS=true
            shift
            ;;
        -y|--yes|--non-interactive)
            NON_INTERACTIVE=true
            shift
            ;;
        --with-hermes|-hermes-setup|--hermes-setup)
            INSTALL_HERMES=true
            shift
            ;;
        *)
            shift
            ;;
    esac
done

echo "======================================================================"
echo "📥 [Step 1/8] Syncing configuration files from GitHub repository"
echo "======================================================================"
if [ ! -d "${SETUP_DIR}/configs" ]; then
    echo "Config directory missing locally. Cloning setup repo from GitHub..."
    TMP_DIR=$(mktemp -d)
    git clone "${REPO_URL}" "${TMP_DIR}"
    cp -r "${TMP_DIR}/configs" "${SETUP_DIR}/"
    rm -rf "${TMP_DIR}"
fi
echo "✅ Configuration files synchronized from GitHub!"

echo "======================================================================"
echo "🚀 [Step 2/8] System Dependencies, Python Tooling, Node.js 22 LTS & Chrome"
echo "======================================================================"
apt-get update -y && apt-get install -y curl git jq python3 python3-pip python3-venv python3-full python3-gi python3-yaml gir1.2-gtk-4.0 gir1.2-webkit-6.0 gir1.2-javascriptcoregtk-6.0 libwebkitgtk-6.0-4 lm-sensors pipx build-essential libffi-dev ufw mesa-vulkan-drivers ca-certificates gnupg

# Install Google Chrome Stable for host-level interactive SSO login (Flatfox, etc.)
if ! command -v google-chrome &>/dev/null; then
    echo "🌐 Installing Google Chrome Stable for interactive SSO login..."
    curl -fsSL https://dl.google.com/linux/linux_signing_key.pub | gpg --dearmor -o /etc/apt/keyrings/google-chrome.gpg --yes
    echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/google-chrome.gpg] http://dl.google.com/linux/chrome/deb/ stable main" | tee /etc/apt/sources.list.d/google-chrome.list > /dev/null
    apt-get update -y && apt-get install -y google-chrome-stable || true
    echo "✅ Google Chrome Stable installed!"
fi

# Purge legacy or conflicting nodejs/npm packages first
apt-get remove -y nodejs npm libnode-dev || true

# Install Node.js 22 LTS system-wide via official NodeSource APT repository
echo "🟢 Installing Node.js 22 LTS system-wide via official NodeSource APT..."
mkdir -p /etc/apt/keyrings
curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key | gpg --dearmor -o /etc/apt/keyrings/nodesource.gpg --yes
echo "deb [signed-by=/etc/apt/keyrings/nodesource.gpg] https://deb.nodesource.com/node_22.x nodistro main" | tee /etc/apt/sources.list.d/nodesource.list > /dev/null

apt-get update -y
apt-get install -y nodejs build-essential
echo "✅ Official APT Node.js $(node -v) & npm $(npm -v) installed in $(which node)!"

# Export ~/.local/bin globally for all desktop GUI sessions
cat <<'EOF' > /etc/profile.d/10-local-bin.sh
if [ -d "$HOME/.local/bin" ] ; then
    case ":$PATH:" in
        *":$HOME/.local/bin:"*) ;;
        *) PATH="$HOME/.local/bin:$PATH" ;;
    esac
fi
export PATH
EOF
chmod +x /etc/profile.d/10-local-bin.sh

if [ "$INSTALL_HERMES" = true ]; then
    echo "⚙️ Installing Hermes Agent non-interactively..."
    curl -fsSL https://hermes-agent.nousresearch.com/install.sh | bash -s -- --non-interactive || true
    
    # Fix permissions on /usr/local/lib/hermes-agent for user npm dependencies (Desktop GUI)
    REAL_USER="${SUDO_USER:-$LOGNAME}"
    for target_dir in "/usr/local/lib/hermes-agent" "${HOME}/.hermes"; do
        if [ -d "${target_dir}" ]; then
            chown -R "${REAL_USER}:${REAL_USER}" "${target_dir}" 2>/dev/null || true
            chmod -R 775 "${target_dir}" 2>/dev/null || true
        fi
    done
    echo "✅ Hermes Agent installed silently and permissions configured for ${REAL_USER}!"
else
    echo "ℹ️ Skipping Hermes Agent installation (use --with-hermes flag to enable)."
fi

echo "======================================================================"
echo "🐳 [Step 3/8] Official Docker Engine & Docker Compose Setup"
echo "======================================================================"
# 1. Stop, unmask and purge legacy or conflicting docker packages
systemctl stop docker.service docker.socket containerd.service 2>/dev/null || true
systemctl unmask docker.service docker.socket 2>/dev/null || true
apt-get remove -y docker.io docker-doc docker-compose docker-compose-v2 podman-docker containerd runc || true

# 2. Add Docker official GPG key & APT repository
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc

echo \
  "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu \
  $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}") stable" | \
  tee /etc/apt/sources.list.d/docker.list > /dev/null

apt-get update -y
if ! apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin; then
    echo "⚠️ Upstream download.docker.com install failed. Falling back to Ubuntu APT docker.io & docker-compose-v2..."
    apt-get install -y docker.io docker-compose-v2 containerd
fi

# 3. Configure Docker log-rotation & variabilized address pool in daemon.json
mkdir -p /etc/docker
cat <<EOF > /etc/docker/daemon.json
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "50m",
    "max-file": "3"
  },
  "default-address-pools": [
    {
      "base": "${DOCKER_SUBNET_POOL:-172.28.0.0/16}",
      "size": 24
    }
  ]
}
EOF

systemctl daemon-reload
systemctl unmask docker.service docker.socket 2>/dev/null || true
systemctl restart docker || systemctl start docker
systemctl enable docker
echo "✅ Official Docker Engine & Compose Plugin installed!"

echo "======================================================================"
echo "👥 [Step 4/8] User Accounts, Permissions & GPU Passthrough Setup"
echo "======================================================================"
groupadd -f ai-services
groupadd -f docker

id -u appmanager &>/dev/null || useradd -r -m -s /bin/bash appmanager

# Dynamically add calling user and all user variants to docker & GPU groups
REAL_USER="${SUDO_USER:-$LOGNAME}"
for u in "$REAL_USER" "hp-amd-localai" "HP-AMD-LocalAI" "appmanager"; do
    if id -u "$u" &>/dev/null; then
        usermod -aG render,video,ai-services,docker "$u"
        echo "✅ User '$u' added to render, video, ai-services, and docker groups!"
    fi
done

chown root:docker /var/run/docker.sock 2>/dev/null || true
chmod 660 /var/run/docker.sock 2>/dev/null || true

mkdir -p /var/lib/ai-models /var/lib/lemonade /home/appmanager/.local/bin
chown -R appmanager:ai-services /var/lib/ai-models /var/lib/lemonade /home/appmanager
chmod -R 775 /var/lib/ai-models /var/lib/lemonade
chmod g+s /var/lib/ai-models /var/lib/lemonade

echo "======================================================================"
echo "🎯 [Step 5/8] Inference Engine Selection (Lemonade vs vLLM vs Dual-Engine)"
echo "======================================================================"
if [ -z "${ENGINE_CHOICE:-}" ]; then
    if [ "${NON_INTERACTIVE}" = true ]; then
        ENGINE_CHOICE="1"
        echo "ℹ️ Non-interactive mode: defaulting to Lemonade engine (ENGINE_CHOICE=1)"
    else
        echo "1) Lemonade (HP Z2 Mini Workstations - AMD Strix Halo / Vulkan)"
        echo "2) vLLM (HP Z6 Server - Multi-GPU / High-Throughput Multi-User)"
        echo "3) Dual-Engine (Lemonade on port 13305 AND vLLM on port 8000)"
        read -rp "Select inference engine [1, 2, or 3]: " ENGINE_CHOICE
    fi
else
    echo "ℹ️ Engine choice pre-selected via CLI flag: ENGINE_CHOICE=${ENGINE_CHOICE}"
fi

if [ "$ENGINE_CHOICE" == "3" ]; then
    export ENGINE="both"
    echo "⚙️ [Dual-Engine Mode] Installing BOTH Lemonade (Snap port 13305) AND vLLM (/var/lib/vllm-env port 8000)..."
    
    # 1. Install Lemonade Snap
    snap install lemonade-server || snap refresh lemonade-server || true
    systemctl disable --now lemonade.service 2>/dev/null || true
    rm -f /etc/systemd/system/lemonade.service
    systemctl daemon-reload
    snap start lemonade-server.daemon 2>/dev/null || systemctl enable --now snap.lemonade-server.daemon.service 2>/dev/null || true
    mkdir -p /var/snap/lemonade-server/common/.cache
    chmod -R 777 /var/snap/lemonade-server/common/.cache 2>/dev/null || true

    # 2. Install vLLM in dedicated venv
    apt-get install -y python3-full python3-venv build-essential libffi-dev
    mkdir -p /var/lib/vllm-env
    python3 -m venv /var/lib/vllm-env
    /var/lib/vllm-env/bin/pip install --upgrade pip setuptools wheel
    /var/lib/vllm-env/bin/pip install vllm torch || true
    chown -R appmanager:ai-services /var/lib/vllm-env 2>/dev/null || true
    
    if [ -f "${SETUP_DIR}/configs/systemd/vllm.service" ]; then
        cp "${SETUP_DIR}/configs/systemd/vllm.service" /etc/systemd/system/vllm.service
    fi
    systemctl daemon-reload
    systemctl enable --now vllm.service
    OPENWEBUI_OPENAI_URL="http://localhost:13305/v1"
elif [ "$ENGINE_CHOICE" == "2" ]; then
    export ENGINE="vllm"
    echo "⚙️ Installing vLLM engine in dedicated venv (/var/lib/vllm-env) for HP Z6 Server..."
    apt-get install -y python3-full python3-venv build-essential libffi-dev
    mkdir -p /var/lib/vllm-env
    python3 -m venv /var/lib/vllm-env
    /var/lib/vllm-env/bin/pip install --upgrade pip setuptools wheel
    /var/lib/vllm-env/bin/pip install vllm torch
    chown -R appmanager:ai-services /var/lib/vllm-env 2>/dev/null || true
    
    if [ -f "${SETUP_DIR}/configs/systemd/vllm.service" ]; then
        cp "${SETUP_DIR}/configs/systemd/vllm.service" /etc/systemd/system/vllm.service
    fi
    systemctl daemon-reload
    systemctl enable --now vllm.service
    OPENWEBUI_OPENAI_URL="http://localhost:8000/v1"
else
    export ENGINE="lemonade"
    echo "⚙️ Installing Lemonade engine via official Snap package..."
    snap install lemonade-server || snap refresh lemonade-server || true
    
    # Clean up any legacy custom systemd service that caused restart loops
    systemctl disable --now lemonade.service 2>/dev/null || true
    rm -f /etc/systemd/system/lemonade.service
    systemctl daemon-reload

    # Start native Snap Lemonade daemon
    snap start lemonade-server.daemon 2>/dev/null || systemctl enable --now snap.lemonade-server.daemon.service 2>/dev/null || true
    
    # Ensure Lemonade cache directory exists with proper write permissions
    mkdir -p /var/snap/lemonade-server/common/.cache
    chmod -R 777 /var/snap/lemonade-server/common/.cache 2>/dev/null || true

    OPENWEBUI_OPENAI_URL="http://localhost:13305/v1"
fi

echo "======================================================================"
echo "🌐 [Step 6/8] Open WebUI Configuration & Network Exposure"
echo "======================================================================"
if [ -z "${NET_CHOICE:-}" ]; then
    if [ "${NON_INTERACTIVE}" = true ]; then
        NET_CHOICE="1"
        echo "ℹ️ Non-interactive mode: defaulting Open WebUI to local access only (127.0.0.1)"
    else
        echo "1) Local access only (127.0.0.1)"
        echo "2) Secure Local Area Network access (192.168.x.x / 0.0.0.0)"
        read -rp "Select Open WebUI network mode [1 or 2]: " NET_CHOICE
    fi
else
    echo "ℹ️ Open WebUI network mode pre-selected via CLI flag: NET_CHOICE=${NET_CHOICE}"
fi

WEBUI_SECRET=$(openssl rand -hex 32)
VENV_WEBUI_PORT="${WEBUI_PORT:-8080}"

if [ "$NET_CHOICE" == "2" ]; then
    WEBUI_HOST="0.0.0.0"
    if [ -z "${ALLOWED_SUBNET:-}" ]; then
        if [ "${NON_INTERACTIVE}" = true ]; then
            echo "❌ Error: --webui-lan requires a CIDR subnet in non-interactive mode (e.g. 192.168.1.0/24)." >&2
            exit 1
        fi
        read -rp "Enter allowed subnet (e.g. 192.168.1.0/24): " ALLOWED_SUBNET
    fi
    ufw allow from "${ALLOWED_SUBNET}" to any port "${VENV_WEBUI_PORT}"
    ufw --force enable || true
    echo "🔒 UFW Firewall configured to allow ${ALLOWED_SUBNET} on port ${VENV_WEBUI_PORT}"
else
    WEBUI_HOST="127.0.0.1"
fi

# Note: Open WebUI is ONLY connected to local inference engine.
# Gemini API Key is NEVER passed or exposed to Open WebUI.
echo "🌐 Installing Open WebUI..."

# Open WebUI requires Python >= 3.11, < 3.13.0a1
PYTHON_BIN="python3"
if ! python3 -c 'import sys; exit(0 if sys.version_info < (3, 13) else 1)' 2>/dev/null; then
    echo "⚙️ Host Python is >= 3.13. Installing Python 3.11 for Open WebUI compatibility..."
    apt-get install -y python3.11 python3.11-venv 2>/dev/null || apt-get install -y python3.12 python3.12-venv 2>/dev/null || true
    if command -v python3.11 &>/dev/null; then
        PYTHON_BIN="python3.11"
    elif command -v python3.12 &>/dev/null; then
        PYTHON_BIN="python3.12"
    fi
fi

mkdir -p /home/appmanager/openwebui-venv
"$PYTHON_BIN" -m venv /home/appmanager/openwebui-venv
/home/appmanager/openwebui-venv/bin/pip install --upgrade pip

if /home/appmanager/openwebui-venv/bin/pip install open-webui; then
    echo "✅ Open WebUI installed successfully in Python virtualenv!"
    cat <<EOF > /home/appmanager/.local/bin/start-open-webui.sh
#!/usr/bin/env bash
export WEBUI_HOST="${WEBUI_HOST}"
export WEBUI_PORT="${VENV_WEBUI_PORT}"
export WEBUI_SECRET_KEY="${WEBUI_SECRET}"
export OPENAI_API_BASE_URL="${OPENWEBUI_OPENAI_URL}"
export CORS_ALLOW_ORIGIN="*"
exec /home/appmanager/openwebui-venv/bin/open-webui serve
EOF
    chmod +x /home/appmanager/.local/bin/start-open-webui.sh
    chown appmanager:ai-services /home/appmanager/.local/bin/start-open-webui.sh

    if [ -f "${SETUP_DIR}/configs/systemd/open-webui.service" ]; then
        cp "${SETUP_DIR}/configs/systemd/open-webui.service" /etc/systemd/system/open-webui.service
    fi
    systemctl daemon-reload
    systemctl enable --now open-webui.service
else
    echo "⚠️ Pip install open-webui failed. Deploying official Docker container fallback..."
    systemctl disable --now open-webui.service 2>/dev/null || true
    rm -f /etc/systemd/system/open-webui.service
    systemctl daemon-reload
    
    DOCKER_WEBUI_PORT="${WEBUI_PORT:-8082}"
    if [ "$NET_CHOICE" == "2" ] && [ "${DOCKER_WEBUI_PORT}" != "${VENV_WEBUI_PORT}" ]; then
        ufw allow from "${ALLOWED_SUBNET}" to any port "${DOCKER_WEBUI_PORT}" || true
    fi
    BIND_PORT="${WEBUI_HOST}:${DOCKER_WEBUI_PORT}:8080"
    docker rm -f open-webui 2>/dev/null || true
    docker run -d \
      --name open-webui \
      -p "${BIND_PORT}" \
      -e WEBUI_HOST="${WEBUI_HOST}" \
      -e WEBUI_PORT="8080" \
      -e WEBUI_SECRET_KEY="${WEBUI_SECRET}" \
      -e OPENAI_API_BASE_URL="${OPENWEBUI_OPENAI_URL}" \
      -e CORS_ALLOW_ORIGIN="*" \
      -v open-webui-data:/app/backend/data \
      --restart always \
      ghcr.io/open-webui/open-webui:main
    echo "✅ Open WebUI container deployed and running on http://${BIND_PORT%:*}/!"
fi

echo "======================================================================"
echo "📥 [Step 7/8] Triggering LLM Model Downloads"
echo "======================================================================"
if [ "${SKIP_MODELS}" = true ]; then
    echo "ℹ️ Skipping model download in setup.sh (--skip-models; delegated to orchestrator)."
elif [ -f "${SETUP_DIR}/download-models.sh" ]; then
    DOWNLOAD_ENGINE_ARG="--${ENGINE}"
    [ "${ENGINE}" = "both" ] && DOWNLOAD_ENGINE_ARG="--both-engines"
    ENGINE="${ENGINE}" bash "${SETUP_DIR}/download-models.sh" "${DOWNLOAD_ENGINE_ARG}"
fi

echo "======================================================================"
echo "🎉 [Step 8/8] System Setup Complete! Selected Engine: ${ENGINE}"
echo "Run 'bash setup-user.sh' under HP-AMD-LocalAI user session."
echo "======================================================================"
