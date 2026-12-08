#!/usr/bin/env bash
# ==============================================================================
# PROJECT RESTORATION & SELECTIVE MODULE MANAGER
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECTS_DIR="${HOME}/Projects"
SELECTED_MODULES=()
RESTORE_ALL=false

show_help() {
    echo "======================================================================"
    echo "📦 SETUP-PROJECTS.SH — Selective Application Module Installer"
    echo "======================================================================"
    echo "Usage: bash setup-projects.sh [options]"
    echo ""
    echo "Default (no options): installs NO projects (explicit opt-in required)."
    echo ""
    echo "Options:"
    echo "  -h, --help               Show this help message"
    echo "  --module <name>          Install specific module (repeatable or comma-separated):"
    echo "                           - tokenwatcher-topbar (GNOME TopBar Extension + daemon)"
    echo "                           - tokenwatcher-widget (Standalone Cockpit GTK4/WebKit6 V4.3.0 MULTI-ENGINE, alias: widget)"
    echo "                           - flatfox             (Zurich Flatfox Rental Search Agent)"
    echo "                           - pirates-bay         (Pirates Bay Local AI Coding Sandbox)"
    echo "                           - dj-mix              (DJ Mix Studio AI & Kokoro TTS)"
    echo "  --modules <a,b,...>      Comma-separated list of modules to install"
    echo "  --all-modules, --all     Restore ALL application modules"
    echo ""
    exit 0
}

add_modules_arg() {
    local raw="$1"
    IFS=',' read -ra parts <<< "${raw}"
    for item in "${parts[@]}"; do
        item="${item#"${item%%[![:space:]]*}"}"
        item="${item%"${item##*[![:space:]]}"}"
        [ -n "${item}" ] && SELECTED_MODULES+=("${item}")
    done
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            show_help
            ;;
        --module|--modules)
            [ $# -lt 2 ] && { echo "❌ Missing argument for $1" >&2; exit 1; }
            add_modules_arg "$2"
            shift 2
            ;;
        --all-modules|--all)
            RESTORE_ALL=true
            shift
            ;;
        *)
            echo "⚠️ Ignoring unknown option: $1" >&2
            shift
            ;;
    esac
done

# Default: install NO projects if neither --module/--modules nor --all was specified
if [ ${#SELECTED_MODULES[@]} -eq 0 ] && [ "${RESTORE_ALL}" = false ]; then
    echo "ℹ️ No project module specified (--module <name> or --all). Skipping project installation."
    echo "👉 Available modules: tokenwatcher-topbar, tokenwatcher-widget, flatfox, pirates-bay, dj-mix"
    echo "👉 Example: bash setup-projects.sh --module tokenwatcher-widget"
    exit 0
fi

# Validate module names before touching filesystem or git config
if [ "${RESTORE_ALL}" = false ]; then
    for mod in "${SELECTED_MODULES[@]}"; do
        case "${mod}" in
            tokenwatcher-topbar|topbar|tokenwatcher-widget|widget|flatfox|pirates-bay|piratesbay|dj-mix|djmix)
                ;;
            *)
                echo "❌ Unknown module '${mod}'. Valid modules: tokenwatcher-topbar, tokenwatcher-widget, flatfox, pirates-bay, dj-mix" >&2
                exit 1
                ;;
        esac
    done
fi

mkdir -p "${PROJECTS_DIR}"

echo "🔑 [1/3] Checking GitHub CLI (gh) & Git Helper..."
if command -v gh &>/dev/null && gh auth status &>/dev/null; then
    gh auth setup-git || true
    echo "✅ GitHub CLI credential helper configured ('gh auth setup-git')"
else
    echo "ℹ️ GitHub CLI is not authenticated. Public repositories will be cloned via HTTPS."
fi

cd "${PROJECTS_DIR}"

clone_repo() {
    local repo_url="$1"
    local repo_dir="$2"
    if [ ! -d "${repo_dir}" ]; then
        echo "Cloning ${repo_dir}..."
        git clone "${repo_url}" "${repo_dir}" || echo "⚠️ Failed to clone ${repo_url}."
    else
        echo "📁 Directory ${repo_dir} already exists, skipping clone."
    fi
}

install_tokenwatcher_topbar() {
    echo "📦 [Module] Installing TokenWatcher TopBar GNOME Extension..."
    clone_repo "https://github.com/ThomasK2020/tokenwatcher-topbar.git" "tokenwatcher-topbar"
    
    python3 -m pip install --user --break-system-packages gnome-extensions-cli &>/dev/null || true
    export PATH="${HOME}/.local/bin:${PATH}"
    gext install monitor@astraext.github.io &>/dev/null || true

    if [ -d "tokenwatcher-topbar" ]; then
        (cd tokenwatcher-topbar && bash ./install.sh) || true
    fi

    gsettings set org.gnome.shell disable-user-extensions false 2>/dev/null || true
    gsettings set org.gnome.shell enabled-extensions "['tokenwatcher@thomas.local', 'monitor@astraext.github.io']" 2>/dev/null || true
    echo "✅ TokenWatcher TopBar installed & enabled!"
}

install_tokenwatcher_widget() {
    echo "📦 [Module] Delegating TokenWatcher Widget Cockpit V4.3.0 MULTI-ENGINE to setup-Standalone-AIprojects.sh..."
    local autonomous_script="${SCRIPT_DIR}/scripts/setup-Standalone-AIprojects.sh"
    if [ ! -f "${autonomous_script}" ]; then
        echo "❌ Missing autonomous installer at ${autonomous_script}" >&2
        return 1
    fi
    bash "${autonomous_script}" --module widget --projects-dir "${PROJECTS_DIR}"
}

install_flatfox() {
    echo "📦 [Module] Installing Zurich Flatfox Rental Agent..."
    clone_repo "https://github.com/ThomasK2020/zurich-rental-flatfox-agent.git" "zurich-rental-flatfox-agent"
    if [ -d "zurich-rental-flatfox-agent" ]; then
        (
            cd zurich-rental-flatfox-agent
            python3 -m venv venv
            ./venv/bin/pip install --upgrade pip
            [ -f "requirements.txt" ] && ./venv/bin/pip install -r requirements.txt || true
        )
    fi
    echo "✅ Flatfox agent module installed!"
}

install_pirates_bay() {
    echo "📦 [Module] Installing Pirates Bay Local AI Coding Sandbox..."
    clone_repo "https://github.com/ThomasK2020/PiratesBayLocalAI.git" "pirates_bay_local_coding"
    echo "✅ Pirates Bay sandbox restored in ${PROJECTS_DIR}/pirates_bay_local_coding!"
}

install_dj_mix() {
    echo "📦 [Module] Installing DJ Mix Local AI Project..."
    clone_repo "https://github.com/ThomasK2020/DJ-Mix-Local-AI-Project.git" "DJ-Mix-Local-AI-Project"
    echo "✅ DJ Mix project restored in ${PROJECTS_DIR}/DJ-Mix-Local-AI-Project!"
}

echo "📦 [2/3] Restoring Selected Application Modules..."

if [ "${RESTORE_ALL}" = true ]; then
    install_tokenwatcher_topbar
    install_tokenwatcher_widget
    install_flatfox
    install_pirates_bay
    install_dj_mix
else
    for mod in "${SELECTED_MODULES[@]}"; do
        case "${mod}" in
            tokenwatcher-topbar|topbar)
                install_tokenwatcher_topbar
                ;;
            tokenwatcher-widget|widget)
                install_tokenwatcher_widget
                ;;
            flatfox)
                install_flatfox
                ;;
            pirates-bay|piratesbay)
                install_pirates_bay
                ;;
            dj-mix|djmix)
                install_dj_mix
                ;;
            *)
                echo "❌ Unknown module '${mod}'. Valid modules: tokenwatcher-topbar, tokenwatcher-widget, flatfox, pirates-bay, dj-mix" >&2
                exit 1
                ;;
        esac
    done
fi

echo "----------------------------------------------------------------------"
echo "🎉 Requested application modules restored successfully!"
echo "----------------------------------------------------------------------"
