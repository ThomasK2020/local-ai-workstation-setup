#!/usr/bin/env bash
# ==============================================================================
# LOCAL AI SYSTEM STATUS & HEALTH CHECK DIAGNOSTIC
# ==============================================================================
set -euo pipefail

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

show_help() {
    echo "======================================================================"
    echo "🔍 LOCALAI-CHECK-STATUS.SH — Health Check & Diagnostic Tool"
    echo "======================================================================"
    echo "Usage: ./localAI-check-status.sh [options]"
    echo ""
    echo "Options:"
    echo "  -h, --help    Show this help message"
    echo ""
    echo "Checks performed:"
    echo "  1. Lemonade Server status & loaded models (Port 13305)"
    echo "  2. vLLM Server status & loaded models (Port 8000)"
    echo "  3. OpenCode Proxy API status (Port 13306 / configured port)"
    echo "  4. Open WebUI status (Port 8082 / 8080)"
    echo "  5. Hermes Agent CLI & active profile name"
    echo "  6. TokenWatcher Telemetry Daemon & IPC state (V4.3.0 MULTI-ENGINE)"
    echo "  7. Docker Engine & running container list"
    echo ""
    exit 0
}

for arg in "$@"; do
    case "$arg" in
        -h|--help)
            show_help
            ;;
    esac
done

echo "======================================================================"
echo -e "${BLUE}🔍 LOCAL AI WORKSTATION STATUS DIAGNOSTIC${NC}"
echo "======================================================================"

# 1. Check Lemonade Server (Port 13305)
echo -n "1. Lemonade Server (Port 13305) : "
if curl -s http://localhost:13305/v1/models >/dev/null 2>&1; then
    MODELS=$(curl -s http://localhost:13305/v1/models | jq -r '.data[].id' 2>/dev/null | tr '\n' ', ' | sed 's/, $//')
    echo -e "${GREEN}🟢 ONLINE${NC} (Models: ${MODELS:-None})"
else
    echo -e "${RED}🔴 OFFLINE${NC} (Service snap.lemonade-server.daemon not responding on port 13305)"
fi

# 2. Check vLLM Server (Port 8000)
echo -n "2. vLLM Server (Port 8000)      : "
if curl -s http://localhost:8000/v1/models >/dev/null 2>&1; then
    VLLM_MODELS=$(curl -s http://localhost:8000/v1/models | jq -r '.data[].id' 2>/dev/null | tr '\n' ', ' | sed 's/, $//')
    echo -e "${GREEN}🟢 ONLINE${NC} (Models: ${VLLM_MODELS:-None})"
else
    echo -e "${YELLOW}⚪ INACTIVE / OPTIONAL${NC} (vLLM service on port 8000 not running)"
fi

# 3. Check OpenCode Python Proxy (Port 13306 or custom port in opencode.json)
PROXY_CHECK_PORT="13306"
if [ -f "${HOME}/.config/opencode/opencode.json" ]; then
    DETECTED_PORT=$(grep -oE '127\.0\.0\.1:[0-9]+|localhost:[0-9]+' "${HOME}/.config/opencode/opencode.json" 2>/dev/null | head -n1 | cut -d: -f2 || true)
    [ -n "${DETECTED_PORT}" ] && [ "${DETECTED_PORT}" != "8000" ] && [ "${DETECTED_PORT}" != "13305" ] && PROXY_CHECK_PORT="${DETECTED_PORT}"
fi
echo -n "3. OpenCode Proxy (Port ${PROXY_CHECK_PORT})  : "
if curl -s "http://127.0.0.1:${PROXY_CHECK_PORT}/v1/models" >/dev/null 2>&1; then
    echo -e "${GREEN}🟢 ONLINE${NC} (Proxy listening on http://127.0.0.1:${PROXY_CHECK_PORT}/v1)"
else
    echo -e "${YELLOW}⚪ INACTIVE / OPTIONAL${NC} (Proxy on port ${PROXY_CHECK_PORT} not running)"
fi

# 4. Check Open WebUI (Port 8082 / 8080)
echo -n "4. Open WebUI (Port 8082/8080)  : "
if curl -s http://localhost:8082 >/dev/null 2>&1; then
    echo -e "${GREEN}🟢 ONLINE${NC} (Running on http://localhost:8082)"
elif curl -s http://localhost:8080 >/dev/null 2>&1; then
    echo -e "${GREEN}🟢 ONLINE${NC} (Running on http://localhost:8080)"
else
    echo -e "${YELLOW}⚪ INACTIVE / OPTIONAL${NC} (Open WebUI container/service not running)"
fi

# 5. Check Hermes Agent Profile
echo -n "5. Hermes Agent CLI/Desktop     : "
if command -v hermes &>/dev/null; then
    ACTIVE_PROF=$(cat ~/.hermes/active_profile 2>/dev/null || echo "default")
    echo -e "${GREEN}🟢 INSTALLED${NC} (Active Profile: '${ACTIVE_PROF}')"
else
    echo -e "${YELLOW}⚪ NOT INSTALLED${NC} (Hermes CLI missing)"
fi

# 6. Check TokenWatcher Cockpit Daemon & IPC State
echo -n "6. TokenWatcher Cockpit Daemon  : "
TW_STATE_FILE="/tmp/tokenwatcher_widget_state.json"
if systemctl --user is-active --quiet tokenwatcher-daemon.service 2>/dev/null; then
    if [ -s "${TW_STATE_FILE}" ]; then
        NOW_TS=$(date +%s)
        FILE_TS=$(stat -c %Y "${TW_STATE_FILE}" 2>/dev/null || echo "${NOW_TS}")
        AGE_S=$(( NOW_TS - FILE_TS ))
        echo -e "${GREEN}🟢 ONLINE${NC} (tokenwatcher-daemon.service active · IPC age: ${AGE_S}s)"
    else
        echo -e "${YELLOW}🟡 STARTING${NC} (tokenwatcher-daemon.service active · awaiting ${TW_STATE_FILE})"
    fi
elif [ -s "/tmp/tokenwatcher_state.json" ]; then
    echo -e "${GREEN}🟢 TOPBAR ONLY${NC} (TopBar IPC active · Cockpit Widget not running)"
else
    echo -e "${YELLOW}⚪ INACTIVE / OPTIONAL${NC} (Opt-in: ./setup-projects.sh --module tokenwatcher-widget)"
fi

# 7. Check Docker Engine & Active Containers
echo "----------------------------------------------------------------------"
echo -e "${BLUE}🐳 Docker Engine & Running Containers:${NC}"
echo "----------------------------------------------------------------------"
if command -v docker &>/dev/null && docker ps >/dev/null 2>&1; then
    RUNNING_COUNT=$(docker ps -q | wc -l)
    if [ "$RUNNING_COUNT" -gt 0 ]; then
        docker ps --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"
    else
        echo "ℹ️ Docker daemon active (0 running containers)."
    fi
else
    echo -e "${RED}🔴 Docker daemon inactive or permission denied.${NC}"
fi

echo "======================================================================"
echo -e "${GREEN}✅ Diagnostic Completed!${NC}"
echo "======================================================================"
