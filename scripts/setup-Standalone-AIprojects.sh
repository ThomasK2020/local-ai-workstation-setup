#!/usr/bin/env bash
# ==============================================================================
# AUTONOMOUS AI PROJECTS & WIDGETS INSTALLER (EXISTING WORKSTATION ENVIRONMENT)
# ==============================================================================
# Purpose:
#   Standalone, non-intrusive installer for user-space AI modules/widgets on an
#   already-configured Linux/GNOME AI workstation (Lemonade, vLLM, Ollama,
#   Open WebUI, Hermes, OpenCode already running).
#
# Guarantees:
#   - Strictly opt-in: installs NOTHING unless --module / --modules is passed.
#   - Never touches Docker, Lemonade, vLLM, Node.js, UFW, models, .env secrets,
#     or global git user identity.
#   - Runs as the desktop user (required for systemd --user & Wayland/DBus) and
#     requests sudo ONLY when a module's required APT package is missing.
#   - Compatible with both local execution and remote pipe (curl ... | bash -s --).
# ==============================================================================
set -euo pipefail

PROJECTS_DIR="${HOME}/Projects"
CUSTOM_TARGET_DIR=""
GIT_BRANCH="main"
SKIP_APT=false
SKIP_PULL=false
AUTOSTART_GUI=false
LAUNCH_AFTER=false
PREPROD_MODE=false
DRY_RUN=false
NON_INTERACTIVE=false

SELECTED_MODULES=()

# ------------------------------------------------------------------------------
# Module Registry Metadata
# To register a new widget/project later:
#   1. Add its entry to list_registered_modules()
#   2. Map its name/aliases in normalize_module_name()
#   3. Implement install_module_<canonical_id>() and route it in dispatch_module()
# ------------------------------------------------------------------------------
list_registered_modules() {
    cat <<'EOF'
Available modules:
  widget               TokenWatcher Cockpit V5.0.1 MULTI-ENGINE (GTK4/WebKitGTK 6.0 + telemetry daemon)
                       Aliases: tokenwatcher-widget, cockpit
                       Repo:    https://github.com/ThomasK2020/TokenWatcherWidget.git
EOF
}

normalize_module_name() {
    local raw="$1"
    case "${raw,,}" in
        widget|tokenwatcher-widget|cockpit)
            echo "widget"
            ;;
        *)
            return 1
            ;;
    esac
}

show_help() {
    cat <<'EOF'
======================================================================
SETUP-STANDALONE-AIPROJECTS.SH — Standalone AI Modules & Widgets Setup
======================================================================
Usage:
  bash scripts/setup-Standalone-AIprojects.sh --module <name> [options]
  curl -fsSL https://raw.githubusercontent.com/ThomasK2020/local-ai-workstation-setup/main/scripts/setup-Standalone-AIprojects.sh | bash -s -- --module widget

Default (no --module option): installs NOTHING (strict opt-in).

Options:
  -h, --help                 Show this help message and exit
  --list-modules             List registered modules and aliases
  --module <name>            Install specific module (repeatable or comma-separated)
  --modules <a,b,...>        Comma-separated list of modules to install
  --projects-dir <dir>       Base parent directory for repositories (default: ~/Projects)
  --dir <path>               Explicit target directory (single-module mode only)
  --branch <name>            Git branch to clone/pull (default: main)
  --no-apt                   Never run sudo apt-get; use user-space typelib fallback
  --no-pull                  Do not git pull if the repository directory already exists
  --autostart-gui            Enable GUI widget autostart on GNOME login (systemd --user)
  --launch                   Launch the widget GUI immediately after installation
  --preprod                  Use preproduction mode when combined with --launch
  --dry-run                  Audit dependencies, paths, and local AI ports with zero changes
  -y, --yes, --non-interactive
                             Run non-interactively (DEBIAN_FRONTEND=noninteractive)

EOF
    list_registered_modules
    echo ""
}

log_info() { echo "[INFO] $*"; }
log_ok()   { echo "[OK]   $*"; }
log_warn() { echo "[WARN] $*" >&2; }
log_err()  { echo "[ERR]  $*" >&2; }
log_dry()  { echo "[DRY-RUN] $*"; }

add_modules_arg() {
    local raw="$1"
    local item=""
    IFS=',' read -ra parts <<< "${raw}"
    for item in "${parts[@]}"; do
        item="${item#"${item%%[![:space:]]*}"}"
        item="${item%"${item##*[![:space:]]}"}"
        if [ -n "${item}" ]; then
            SELECTED_MODULES+=("${item}")
        fi
    done
}

# ------------------------------------------------------------------------------
# Parse CLI Arguments
# ------------------------------------------------------------------------------
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            show_help
            exit 0
            ;;
        --list-modules)
            list_registered_modules
            exit 0
            ;;
        --module|--modules)
            [ $# -lt 2 ] && { log_err "Missing module name for $1"; exit 1; }
            add_modules_arg "$2"
            shift 2
            ;;
        --projects-dir)
            [ $# -lt 2 ] && { log_err "Missing directory path for $1"; exit 1; }
            PROJECTS_DIR="$2"
            shift 2
            ;;
        --dir)
            [ $# -lt 2 ] && { log_err "Missing directory path for $1"; exit 1; }
            CUSTOM_TARGET_DIR="$2"
            shift 2
            ;;
        --branch)
            [ $# -lt 2 ] && { log_err "Missing branch name for $1"; exit 1; }
            GIT_BRANCH="$2"
            shift 2
            ;;
        --no-apt)
            SKIP_APT=true
            shift
            ;;
        --no-pull)
            SKIP_PULL=true
            shift
            ;;
        --autostart-gui)
            AUTOSTART_GUI=true
            shift
            ;;
        --launch)
            LAUNCH_AFTER=true
            shift
            ;;
        --preprod)
            PREPROD_MODE=true
            shift
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        -y|--yes|--non-interactive)
            NON_INTERACTIVE=true
            shift
            ;;
        *)
            log_err "Unknown option: $1 (use --help for usage)"
            exit 1
            ;;
    esac
done

# Strict opt-in: do nothing if no module was requested
if [ ${#SELECTED_MODULES[@]} -eq 0 ]; then
    log_info "No module specified. Strict opt-in mode: 0 changes performed."
    list_registered_modules
    echo ""
    log_info "Example: bash scripts/setup-Standalone-AIprojects.sh --module widget"
    exit 0
fi

# Refuse direct root execution to protect user-level systemd, DBus, and HOME paths
if [ "${EUID}" -eq 0 ]; then
    log_err "Do not run this script as root/sudo directly."
    log_err "It configures user-space systemd services (~/.config/systemd/user) and desktop launchers."
    log_err "Re-run as your standard user; sudo will be requested automatically only if APT packages are missing."
    exit 1
fi

# Validate and deduplicate requested module names upfront
CANONICAL_MODULES=()
for raw_mod in "${SELECTED_MODULES[@]}"; do
    if ! canon="$(normalize_module_name "${raw_mod}")"; then
        log_err "Unknown module '${raw_mod}'."
        list_registered_modules >&2
        exit 1
    fi
    already_added=false
    for existing in "${CANONICAL_MODULES[@]+"${CANONICAL_MODULES[@]}"}"; do
        if [ "${existing}" = "${canon}" ]; then
            already_added=true
            break
        fi
    done
    if [ "${already_added}" = false ]; then
        CANONICAL_MODULES+=("${canon}")
    fi
done

if [ -n "${CUSTOM_TARGET_DIR}" ] && [ ${#CANONICAL_MODULES[@]} -gt 1 ]; then
    log_err "--dir <path> can only be used when installing a single module. Use --projects-dir <dir> for multiple modules."
    exit 1
fi

# ------------------------------------------------------------------------------
# Environment & Session Helpers (SSH / sudo -u safe systemd --user resolution)
# ------------------------------------------------------------------------------
ensure_user_systemd_env() {
    local uid
    uid="$(id -u)"
    if [ -z "${XDG_RUNTIME_DIR:-}" ] && [ -d "/run/user/${uid}" ]; then
        export XDG_RUNTIME_DIR="/run/user/${uid}"
    fi
    if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -S "${XDG_RUNTIME_DIR}/bus" ]; then
        export DBUS_SESSION_BUS_ADDRESS="unix:path=${XDG_RUNTIME_DIR}/bus"
    fi
}

has_user_systemd_bus() {
    ensure_user_systemd_env
    systemctl --user show-environment >/dev/null 2>&1
}

# Run sudo safely even when the script itself is piped via 'curl ... | bash'
run_sudo_apt() {
    if [ "${NON_INTERACTIVE}" = true ]; then
        sudo -n env DEBIAN_FRONTEND=noninteractive "$@"
    elif [ -c /dev/tty ] && { true </dev/tty; } 2>/dev/null; then
        sudo env DEBIAN_FRONTEND=noninteractive "$@" </dev/tty
    else
        sudo env DEBIAN_FRONTEND=noninteractive "$@"
    fi
}

ensure_apt_packages() {
    local missing_pkgs=()
    local pkg=""
    for pkg in "$@"; do
        if ! dpkg -s "${pkg}" >/dev/null 2>&1; then
            missing_pkgs+=("${pkg}")
        fi
    done

    if [ ${#missing_pkgs[@]} -eq 0 ]; then
        log_ok "All required APT packages are already installed ($*)."
        return 0
    fi

    log_info "Missing APT packages detected: ${missing_pkgs[*]}"
    if [ "${DRY_RUN}" = true ]; then
        if [ "${SKIP_APT}" = true ]; then
            log_dry "Would skip APT (--no-apt) and attempt user-space typelib fallback."
        else
            log_dry "Would run: sudo apt-get update && sudo apt-get install -y ${missing_pkgs[*]}"
        fi
        return 0
    fi

    if [ "${SKIP_APT}" = true ]; then
        log_warn "--no-apt specified; skipping sudo apt-get install for: ${missing_pkgs[*]}"
        return 0
    fi

    if ! command -v apt-get >/dev/null 2>&1; then
        log_warn "apt-get not found on this distribution; skipping package install."
        return 0
    fi

    log_info "Installing missing APT dependencies via sudo..."
    run_sudo_apt apt-get update -y
    run_sudo_apt apt-get install -y "${missing_pkgs[@]}"
    log_ok "APT dependencies installed: ${missing_pkgs[*]}"
}

ensure_webkit6_user_typelibs() {
    local sys_wk="" sys_jsc=""
    sys_wk="$(compgen -G "/usr/lib/*/girepository-1.0/WebKit-6.0.typelib" | head -n 1 || true)"
    sys_jsc="$(compgen -G "/usr/lib/*/girepository-1.0/JavaScriptCore-6.0.typelib" | head -n 1 || true)"
    local user_typelib_dir="${HOME}/.local/lib/girepository-1.0"
    local user_wk="${user_typelib_dir}/WebKit-6.0.typelib"
    local user_jsc="${user_typelib_dir}/JavaScriptCore-6.0.typelib"

    if { [ -n "${sys_wk}" ] || [ -f "${user_wk}" ]; } && \
       { [ -n "${sys_jsc}" ] || [ -f "${user_jsc}" ]; }; then
        log_ok "WebKit-6.0 and JavaScriptCore-6.0 GI typelibs are available."
        return 0
    fi

    if [ "${DRY_RUN}" = true ]; then
        log_dry "WebKit-6.0/JavaScriptCore-6.0 typelibs missing; would extract via 'apt-get download' into ${user_typelib_dir} (no sudo required)."
        return 0
    fi

    if command -v apt-get >/dev/null 2>&1 && command -v dpkg-deb >/dev/null 2>&1; then
        log_info "Extracting WebKit-6.0 GI typelibs into user-space (${user_typelib_dir}, zero sudo)..."
        local tmp_gir
        tmp_gir="$(mktemp -d)"
        mkdir -p "${user_typelib_dir}"
        (
            cd "${tmp_gir}"
            apt-get download gir1.2-webkit-6.0 gir1.2-javascriptcoregtk-6.0 >/dev/null 2>&1 || true
            for deb in *.deb; do
                [ -f "${deb}" ] && dpkg-deb -x "${deb}" "${tmp_gir}/extracted"
            done
            cp -f "${tmp_gir}"/extracted/usr/lib/*/girepository-1.0/*.typelib "${user_typelib_dir}/" 2>/dev/null || true
        )
        rm -rf "${tmp_gir}"
    fi

    # Fallback to system APT install only if user-space extraction did not produce both typelibs
    if [ ! -f "${user_wk}" ] || [ ! -f "${user_jsc}" ]; then
        ensure_apt_packages gir1.2-webkit-6.0 gir1.2-javascriptcoregtk-6.0
    else
        log_ok "User-space WebKit-6.0 GI typelibs installed in ${user_typelib_dir}."
    fi
}

sync_git_repository() {
    local repo_url="$1"
    local target_dir="$2"
    local branch="$3"

    if [ ! -d "${target_dir}" ]; then
        if [ "${DRY_RUN}" = true ]; then
            log_dry "Would clone ${repo_url} (branch: ${branch}) -> ${target_dir}"
            return 0
        fi
        mkdir -p "$(dirname "${target_dir}")"
        log_info "Cloning ${repo_url} (branch: ${branch}) into ${target_dir}..."
        git clone --branch "${branch}" "${repo_url}" "${target_dir}"
        log_ok "Repository cloned into ${target_dir}"
        return 0
    fi

    # Resolve git root (supports direct clone or parent wrapper containing Widget/)
    local git_dir="${target_dir}"
    if [ ! -d "${git_dir}/.git" ] && [ -d "${target_dir}/Widget/.git" ]; then
        git_dir="${target_dir}/Widget"
    fi

    if [ ! -d "${git_dir}/.git" ]; then
        log_warn "Directory ${target_dir} exists without a .git directory; using files in place."
        return 0
    fi

    if [ "${SKIP_PULL}" = true ]; then
        log_info "Existing repository found at ${git_dir} (--no-pull set; skipping git pull)."
        return 0
    fi

    # Preserve any local user customization (such as config/tokenwatcher.yaml)
    if [ -n "$(git -C "${git_dir}" status --porcelain --untracked-files=no 2>/dev/null || true)" ]; then
        log_warn "Local tracked modifications detected in ${git_dir} (preserving local config; skipping git pull)."
        return 0
    fi

    if [ "${DRY_RUN}" = true ]; then
        local head_ref
        head_ref="$(git -C "${git_dir}" rev-parse --short HEAD 2>/dev/null || echo 'unknown')"
        log_dry "Clean repository at ${git_dir} (HEAD ${head_ref}); would run: git pull --ff-only origin ${branch}"
        return 0
    fi

    log_info "Updating existing repository at ${git_dir} (fast-forward only)..."
    if git -C "${git_dir}" fetch origin "${branch}" >/dev/null 2>&1 && \
       git -C "${git_dir}" pull --ff-only origin "${branch}"; then
        log_ok "Repository updated to $(git -C "${git_dir}" rev-parse --short HEAD)."
    else
        log_warn "Fast-forward pull skipped or offline; keeping current local revision."
    fi
}

# Passive TCP probe on 127.0.0.1 using Python stdlib (no curl/nc dependency)
probe_tcp_port() {
    local host="$1"
    local port="$2"
    /usr/bin/python3 - "${host}" "${port}" <<'PY'
import socket, sys
host, port = sys.argv[1], int(sys.argv[2])
s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
s.settimeout(0.35)
try:
    s.connect((host, port))
    sys.exit(0)
except OSError:
    sys.exit(1)
finally:
    s.close()
PY
}

audit_existing_ai_environment() {
    local config_file="${1:-}"
    echo "----------------------------------------------------------------------"
    log_info "Passive Discovery of Existing Local AI Services (read-only):"

    local services=(
        "Lemonade Admin API|127.0.0.1|13305"
        "Vulkan llama-server|127.0.0.1|8001"
        "Vulkan llama-server (2)|127.0.0.1|8002"
        "OpenCode Proxy|127.0.0.1|13306"
        "vLLM ROCm Engine|127.0.0.1|8000"
        "ComfyUI ROCm Engine|127.0.0.1|8188"
        "Open WebUI (venv)|127.0.0.1|8080"
        "Open WebUI (Docker)|127.0.0.1|8082"
        "Ollama Engine|127.0.0.1|11434"
    )

    local openwebui_8080=false
    local openwebui_8082=false
    local entry="" name="" host="" port=""

    for entry in "${services[@]}"; do
        IFS='|' read -r name host port <<< "${entry}"
        if probe_tcp_port "${host}" "${port}"; then
            printf "  [ONLINE]   %-22s (%s:%s)\n" "${name}" "${host}" "${port}"
            [ "${port}" = "8080" ] && openwebui_8080=true
            [ "${port}" = "8082" ] && openwebui_8082=true
        else
            printf "  [OFFLINE]  %-22s (%s:%s)\n" "${name}" "${host}" "${port}"
        fi
    done

    if [ -d "${HOME}/.hermes" ]; then
        printf "  [DETECTED] %-22s (%s)\n" "Hermes Agent State" "${HOME}/.hermes"
    fi
    if [ -f "${HOME}/.local/share/opencode/opencode.db" ]; then
        printf "  [DETECTED] %-22s (%s)\n" "OpenCode SQLite DB" "${HOME}/.local/share/opencode/opencode.db"
    fi
    for gtt_file in /sys/class/drm/card*/device/mem_info_gtt_total; do
        if [ -f "${gtt_file}" ]; then
            local gtt_gib
            gtt_gib="$(awk '{ printf "%.2f", $1 / 1073741824 }' "${gtt_file}")"
            printf "  [AMDGPU]   %-22s (%s GiB)\n" "ROCm KFD/GTT Ceiling" "${gtt_gib}"
            break
        fi
    done

    if [ "${openwebui_8080}" = false ] && [ "${openwebui_8082}" = true ]; then
        log_info "Note: Open WebUI is active on Docker port 8082 (default in config/tokenwatcher.yaml is 8080)."
        if [ -n "${config_file}" ] && [ -f "${config_file}" ]; then
            log_info "To monitor Open WebUI on 8082, update services.open_webui.port in ${config_file}"
        fi
    fi
    echo "----------------------------------------------------------------------"
}

# ==============================================================================
# MODULE IMPLEMENTATION: widget (TokenWatcher Cockpit V5.0.1 MULTI-ENGINE)
# ==============================================================================
install_module_widget() {
    local repo_url="https://github.com/ThomasK2020/TokenWatcherWidget.git"
    local target_dir="${CUSTOM_TARGET_DIR:-${PROJECTS_DIR}/TokenWatcherWidget}"

    echo "======================================================================"
    log_info "Module: widget — TokenWatcher Cockpit V5.0.1 MULTI-ENGINE"
    log_info "Target directory: ${target_dir}"
    echo "======================================================================"

    # 1. Check required core APT packages (only calls sudo if a core binary/library package is missing;
    #    if sudo APT is needed anyway, include WebKit-6.0 GI typelib packages in the same transaction)
    local core_pkgs=(
        git
        python3
        python3-venv
        python3-yaml
        python3-gi
        gir1.2-gtk-4.0
        libwebkitgtk-6.0-4
    )
    local core_missing=false
    local p=""
    for p in "${core_pkgs[@]}"; do
        if ! dpkg -s "${p}" >/dev/null 2>&1; then
            core_missing=true
            break
        fi
    done

    if [ "${core_missing}" = true ]; then
        ensure_apt_packages "${core_pkgs[@]}" gir1.2-webkit-6.0 gir1.2-javascriptcoregtk-6.0
    else
        log_ok "All core APT packages are already installed (${core_pkgs[*]})."
    fi
    ensure_webkit6_user_typelibs

    if ! dpkg -s lm-sensors >/dev/null 2>&1; then
        log_info "Optional package 'lm-sensors' is not installed (non-blocking: sysfs/hwmon probe works natively)."
    fi

    # 2. Clone or fast-forward update repository
    sync_git_repository "${repo_url}" "${target_dir}" "${GIT_BRANCH}"

    local widget_root="${target_dir}"
    if [ -d "${target_dir}/Widget" ] && [ -f "${target_dir}/Widget/scripts/install_local_widget.sh" ]; then
        widget_root="${target_dir}/Widget"
    fi

    if [ "${DRY_RUN}" = true ]; then
        ensure_user_systemd_env
        if has_user_systemd_bus; then
            log_dry "User systemd bus is reachable (XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-unset})."
        else
            log_dry "User systemd bus is currently unreachable; symlink fallback would be used."
        fi
        log_dry "Would execute local installer: ${widget_root}/scripts/install_local_widget.sh"
        log_dry "Would verify Python>=3.11, PyYAML, Gtk 4.0, and WebKit 6.0 imports."
        log_dry "Would enable & restart tokenwatcher-daemon.service (autostart-gui=${AUTOSTART_GUI})."
        audit_existing_ai_environment "${widget_root}/config/tokenwatcher.yaml"
        log_ok "Dry-run completed for module 'widget' (0 changes made)."
        return 0
    fi

    if [ ! -f "${widget_root}/scripts/install_local_widget.sh" ]; then
        log_err "Expected installer missing at ${widget_root}/scripts/install_local_widget.sh"
        exit 1
    fi

    # 3. Delegate .venv, systemd unit generation, and .desktop creation to module's local installer
    ensure_user_systemd_env
    chmod +x "${widget_root}"/scripts/*.sh 2>/dev/null || true

    if has_user_systemd_bus; then
        (
            cd "${widget_root}"
            bash ./scripts/install_local_widget.sh
        )
    else
        # Offline/pre-login fallback when user systemd bus is not running yet
        log_warn "User systemd D-Bus is inactive; installing venv, unit files, and .desktop without live daemon-reload."
        (
            cd "${widget_root}"
            # Temporarily shadow systemctl only for the daemon-reload line inside install_local_widget.sh
            tmp_bin="$(mktemp -d)"
            printf '#!/usr/bin/env bash\nexit 0\n' > "${tmp_bin}/systemctl"
            chmod +x "${tmp_bin}/systemctl"
            PATH="${tmp_bin}:${PATH}" bash ./scripts/install_local_widget.sh
            rm -rf "${tmp_bin}"
        )
    fi

    # Normalize generated systemd --user unit paths to use %h instead of hardcoded ${HOME}
    # (guarantees portability across workstations / accounts even on older widget revisions)
    /usr/bin/python3 - "${HOME}" <<'PY'
import sys
from pathlib import Path

home = sys.argv[1].rstrip("/")
unit_dir = Path(home) / ".config" / "systemd" / "user"
for unit_name in ("tokenwatcher-daemon.service", "tokenwatcher-widget.service"):
    unit_file = unit_dir / unit_name
    if unit_file.is_file():
        raw = unit_file.read_text(encoding="utf-8")
        normalized = raw.replace(f"={home}/", "=%h/")
        if normalized != raw:
            unit_file.write_text(normalized, encoding="utf-8")
PY

    # 4. Headless Python & GI runtime smoke-test (verifies .venv, yaml, Gtk 4.0, WebKit 6.0 & C shared libs)
    local venv_py="${widget_root}/.venv/bin/python3"
    if [ ! -x "${venv_py}" ]; then
        log_err "Hybrid virtualenv Python missing at ${venv_py}"
        exit 1
    fi

    log_info "Running headless runtime smoke-test (Python 3.11+, PyYAML, GTK 4.0, WebKitGTK 6.0)..."
    DISPLAY="" WAYLAND_DISPLAY="" "${venv_py}" - <<'PY'
import os
import sys
from pathlib import Path

if sys.version_info < (3, 11):
    raise SystemExit(f"Python >= 3.11 required, found {sys.version.split()[0]}")

import yaml  # noqa: F401

local_typelib = str(Path.home() / ".local" / "lib" / "girepository-1.0")
if Path(local_typelib).is_dir():
    cur = os.environ.get("GI_TYPELIB_PATH", "")
    os.environ["GI_TYPELIB_PATH"] = f"{local_typelib}:{cur}" if cur else local_typelib

import gi
gi.require_version("Gtk", "4.0")
gi.require_version("WebKit", "6.0")
from gi.repository import Gtk, WebKit  # noqa: F401
print(f"Runtime verified: Python {sys.version.split()[0]}, PyYAML OK, Gtk {Gtk._version}, WebKit {WebKit._version}")
PY
    log_ok "Headless runtime smoke-test passed."

    # 5. Enable & restart telemetry daemon (and optional GUI autostart)
    local user_systemd_dir="${HOME}/.config/systemd/user"
    if has_user_systemd_bus; then
        systemctl --user daemon-reload
        systemctl --user enable tokenwatcher-daemon.service >/dev/null 2>&1 || true
        systemctl --user restart tokenwatcher-daemon.service
        log_ok "Service tokenwatcher-daemon.service enabled and active."

        if [ "${AUTOSTART_GUI}" = true ]; then
            systemctl --user enable tokenwatcher-widget.service >/dev/null 2>&1 || true
            log_ok "GUI autostart enabled (tokenwatcher-widget.service)."
        fi
    else
        mkdir -p "${user_systemd_dir}/default.target.wants"
        ln -sf "${user_systemd_dir}/tokenwatcher-daemon.service" \
            "${user_systemd_dir}/default.target.wants/tokenwatcher-daemon.service"
        if [ "${AUTOSTART_GUI}" = true ]; then
            mkdir -p "${user_systemd_dir}/graphical-session.target.wants"
            ln -sf "${user_systemd_dir}/tokenwatcher-widget.service" \
                "${user_systemd_dir}/graphical-session.target.wants/tokenwatcher-widget.service"
        fi
        log_warn "Daemon enabled via systemd symlink fallback (will start automatically on next user login)."
    fi

    # 6. Verify IPC telemetry state generation (/tmp/tokenwatcher_widget_state.json)
    local config_file="${widget_root}/config/tokenwatcher.yaml"
    local ipc_state_file="/tmp/tokenwatcher_widget_state.json"
    if [ -f "${config_file}" ]; then
        ipc_state_file="$("${venv_py}" - "${config_file}" <<'PY'
import sys, yaml
with open(sys.argv[1], "r", encoding="utf-8") as fh:
    cfg = yaml.safe_load(fh) or {}
print((cfg.get("ipc") or {}).get("state_file") or "/tmp/tokenwatcher_widget_state.json")
PY
)"
    fi

    if has_user_systemd_bus; then
        local ipc_ready=false
        for _ in $(seq 1 10); do
            if [ -s "${ipc_state_file}" ]; then
                ipc_ready=true
                break
            fi
            sleep 0.5
        done
        if [ "${ipc_ready}" = true ]; then
            log_ok "Telemetry IPC verified: ${ipc_state_file} is live."
        else
            log_warn "IPC file ${ipc_state_file} not populated yet; check: systemctl --user status tokenwatcher-daemon.service"
        fi
    fi

    # 7. Passive scan of already-running AI services on this workstation
    audit_existing_ai_environment "${config_file}"

    log_ok "TokenWatcher Cockpit V5.0.1 installed in ${widget_root}"
    log_info "Launch GUI (production):    ${widget_root}/scripts/start_widget.sh"
    log_info "Launch GUI (preproduction): ${widget_root}/scripts/start_widget.sh --preprod"

    if [ "${LAUNCH_AFTER}" = true ]; then
        if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ]; then
            log_warn "--launch requested, but no DISPLAY/WAYLAND_DISPLAY detected in current shell."
        else
            local launch_args=()
            [ "${PREPROD_MODE}" = true ] && launch_args+=("--preprod")
            log_info "Launching TokenWatcher Cockpit GUI (${launch_args[*]:-prod})..."
            nohup "${widget_root}/scripts/start_widget.sh" "${launch_args[@]+"${launch_args[@]}"}" \
                >/tmp/tokenwatcher-widget-gui.log 2>&1 &
        fi
    fi
}

# ------------------------------------------------------------------------------
# Module Dispatcher
# ------------------------------------------------------------------------------
dispatch_module() {
    local mod="$1"
    case "${mod}" in
        widget)
            install_module_widget
            ;;
        *)
            log_err "No installer registered for canonical module '${mod}'."
            exit 1
            ;;
    esac
}

for mod in "${CANONICAL_MODULES[@]}"; do
    dispatch_module "${mod}"
done

echo "======================================================================"
if [ "${DRY_RUN}" = true ]; then
    log_ok "Autonomous dry-run finished for module(s): ${CANONICAL_MODULES[*]}"
else
    log_ok "Autonomous setup finished for module(s): ${CANONICAL_MODULES[*]}"
fi
echo "======================================================================"
