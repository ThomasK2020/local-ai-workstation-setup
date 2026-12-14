#!/usr/bin/env bash
# ==============================================================================
# AMD STRIX HALO (gfx1151) ROCm GTT / TTM & DOCKER HOST COMPLIANCE TUNER
# ==============================================================================
# Purpose:
#   1. Raises Linux AMDGPU GTT & TTM pinned memory ceiling from 22.78 GiB to
#      36.00 GiB (without touching UEFI BIOS 16 GB UMA Frame Buffer), unlocking
#      30B-A3B AWQ (64k ctx) and Dual-Engine ROCm workloads under /dev/kfd.
#   2. Configures global Docker JSON log rotation (/etc/docker/daemon.json) to
#      50m x 3 files to protect NVMe wear from 1 Hz telemetry polling.
#   3. Configures unlimited memlock (/etc/security/limits.d/99-ai-rocm-memlock.conf)
#      for native ROCm/HSA workloads outside Docker.
#   4. Preserves timestamped backups and supports instant --rollback.
# ==============================================================================
set -euo pipefail

GRUB_FILE="/etc/default/grub"
BACKUP_DIR="/var/backups/strixhalo-rocm-tuning"
DOCKER_DAEMON_JSON="/etc/docker/daemon.json"
MEMLOCK_LIMITS_FILE="/etc/security/limits.d/99-ai-rocm-memlock.conf"

# 36 GiB GTT = 36864 MiB = 9,437,184 pages of 4 KiB (leaves ~9.6 GiB protected for Linux OS
# when BIOS UMA Frame Buffer is 16 GiB / 45.6 GiB visible RAM).
TARGET_GTTSIZE_MB="${TARGET_GTTSIZE_MB:-36864}"
TARGET_TTM_PAGES="$(( TARGET_GTTSIZE_MB * 256 ))"
KERNEL_ARGS="amdgpu.gttsize=${TARGET_GTTSIZE_MB} ttm.pages_limit=${TARGET_TTM_PAGES} ttm.page_pool_size=${TARGET_TTM_PAGES}"

show_status() {
    echo "=== Current Kernel Cmdline ==="
    cat /proc/cmdline
    echo ""
    echo "=== Current GRUB_CMDLINE_LINUX_DEFAULT (${GRUB_FILE}) ==="
    grep -E '^GRUB_CMDLINE_LINUX_DEFAULT=' "${GRUB_FILE}" || true
    echo ""
    echo "=== Live GTT / VRAM / TTM Limits ==="
    for f in /sys/class/drm/card*/device/mem_info_{vram,gtt}_{used,total}; do
        [ -f "$f" ] && awk -v n="$(basename "$f")" '{ printf "  %-22s %.2f GiB\n", n":", $1/1073741824 }' "$f"
    done
    [ -f /sys/module/ttm/parameters/pages_limit ] && \
        echo "  ttm.pages_limit:       $(cat /sys/module/ttm/parameters/pages_limit) pages"
    echo ""
    echo "=== Docker Log Rotation (${DOCKER_DAEMON_JSON}) ==="
    if [ -f "${DOCKER_DAEMON_JSON}" ]; then
        cat "${DOCKER_DAEMON_JSON}"
    else
        echo "  [MISSING] ${DOCKER_DAEMON_JSON}"
    fi
    echo ""
    echo "=== Host ROCm Memlock Limit (${MEMLOCK_LIMITS_FILE}) ==="
    if [ -f "${MEMLOCK_LIMITS_FILE}" ]; then
        cat "${MEMLOCK_LIMITS_FILE}"
    else
        echo "  [MISSING] ${MEMLOCK_LIMITS_FILE}"
    fi
}

compute_patched_grub() {
    /usr/bin/python3 - "${GRUB_FILE}" "${KERNEL_ARGS}" <<'PY'
import re
import sys

grub_path, new_args = sys.argv[1], sys.argv[2]
with open(grub_path, "r", encoding="utf-8") as fh:
    content = fh.read()

pattern = re.compile(r'^(GRUB_CMDLINE_LINUX_DEFAULT=")([^"]*)(")', re.MULTILINE)
match = pattern.search(content)
if not match:
    raise SystemExit("ERROR: GRUB_CMDLINE_LINUX_DEFAULT not found in /etc/default/grub")

existing_tokens = match.group(2).split()
filtered = [
    tok for tok in existing_tokens
    if not tok.startswith(("amdgpu.gttsize=", "ttm.pages_limit=", "ttm.page_pool_size="))
]
filtered.extend(new_args.split())
updated_line = f'{match.group(1)}{" ".join(filtered)}{match.group(3)}'
patched = content[:match.start()] + updated_line + content[match.end():]
sys.stdout.write(patched)
PY
}

run_dry_run() {
    echo "[DRY-RUN] Target kernel parameters (no BIOS change): ${KERNEL_ARGS}"
    echo "[DRY-RUN] Proposed ${GRUB_FILE} diff:"
    diff -u "${GRUB_FILE}" <(compute_patched_grub) || true
    echo ""
    echo "[DRY-RUN] Would ensure ${DOCKER_DAEMON_JSON} has json-file max-size=50m, max-file=3"
    echo "[DRY-RUN] Would write ${MEMLOCK_LIMITS_FILE} (* soft/hard memlock unlimited)"
    echo "[DRY-RUN] Would run: update-grub (takes effect on next reboot)"
}

require_root() {
    if [ "${EUID}" -ne 0 ]; then
        echo "[ERR] Root privileges required for /etc/ modifications." >&2
        echo "      Run interactively: sudo $0 ${1:---apply}" >&2
        exit 1
    fi
}

run_apply() {
    require_root "--apply"
    mkdir -p "${BACKUP_DIR}" /etc/docker /etc/security/limits.d
    local ts
    ts="$(date +%Y%m%d-%H%M%S)"

    if [ ! -f "${BACKUP_DIR}/grub.baseline" ]; then
        cp -a "${GRUB_FILE}" "${BACKUP_DIR}/grub.baseline"
    fi
    cp -a "${GRUB_FILE}" "${BACKUP_DIR}/grub.bak-${ts}"
    echo "[OK] Backed up ${GRUB_FILE} -> ${BACKUP_DIR}/grub.bak-${ts}"

    local tmp_grub
    tmp_grub="$(mktemp)"
    compute_patched_grub > "${tmp_grub}"
    install -m 0644 "${tmp_grub}" "${GRUB_FILE}"
    rm -f "${tmp_grub}"
    echo "[OK] Updated ${GRUB_FILE} with: ${KERNEL_ARGS}"

    update-grub
    echo "[OK] GRUB bootloader configuration regenerated."

    if [ -f "${DOCKER_DAEMON_JSON}" ]; then
        cp -a "${DOCKER_DAEMON_JSON}" "${BACKUP_DIR}/daemon.json.bak-${ts}"
        /usr/bin/python3 - "${DOCKER_DAEMON_JSON}" <<'PY'
import json, sys
p = sys.argv[1]
with open(p, "r", encoding="utf-8") as fh:
    data = json.load(fh)
data.setdefault("log-driver", "json-file")
opts = data.setdefault("log-opts", {})
opts.setdefault("max-size", "50m")
opts.setdefault("max-file", "3")
with open(p, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
    fh.write("\n")
PY
        echo "[OK] Merged log rotation settings into existing ${DOCKER_DAEMON_JSON}."
    else
        cat > "${DOCKER_DAEMON_JSON}" <<'EOF'
{
  "log-driver": "json-file",
  "log-opts": {
    "max-size": "50m",
    "max-file": "3"
  }
}
EOF
        chmod 0644 "${DOCKER_DAEMON_JSON}"
        echo "[OK] Created ${DOCKER_DAEMON_JSON} (50m x 3 log rotation)."
    fi

    cat > "${MEMLOCK_LIMITS_FILE}" <<'EOF'
# Allow ROCm / KFD / HSA pinned memory allocations without 8 MiB default cap
*               soft    memlock         unlimited
*               hard    memlock         unlimited
EOF
    chmod 0644 "${MEMLOCK_LIMITS_FILE}"
    echo "[OK] Created ${MEMLOCK_LIMITS_FILE}."
    echo ""
    echo "[NEXT] Reboot at your convenience to activate the 36.00 GiB ROCm GTT pool."
}

run_rollback() {
    require_root "--rollback"
    if [ -f "${BACKUP_DIR}/grub.baseline" ]; then
        cp -a "${BACKUP_DIR}/grub.baseline" "${GRUB_FILE}"
        update-grub
        echo "[OK] Restored baseline ${GRUB_FILE} and ran update-grub."
    else
        echo "[WARN] No baseline backup found at ${BACKUP_DIR}/grub.baseline."
    fi
    rm -f "${MEMLOCK_LIMITS_FILE}"
    echo "[OK] Removed ${MEMLOCK_LIMITS_FILE}."
}

case "${1:---status}" in
    --status|status)
        show_status
        ;;
    --dry-run|dry-run)
        run_dry_run
        ;;
    --apply|apply)
        run_apply
        ;;
    --rollback|rollback)
        run_rollback
        ;;
    *)
        echo "Usage: $(basename "$0") {--status|--dry-run|--apply|--rollback}"
        exit 1
        ;;
esac
