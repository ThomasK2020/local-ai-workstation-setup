#!/usr/bin/env bash
# ==============================================================================
# DEMO SCENE SWITCHER FOR AMD STRIX HALO (gfx1151 / Radeon 8060S)
# ==============================================================================
# Cleanly orchestrates mutually-safe GPU memory transitions across:
#   1. vulkan        -> Lemonade (Vulkan RADV) + OpenCode (:13306) + Flux.2
#   2. lemonade-rocm -> Lemonade (llamacpp:rocm direct backend on :13305)
#   3. vllm          -> vLLM 0.35.0+strix ROCm container (:8000, FP8 KV + APC)
#   4. comfy         -> ComfyUI native ROCm 7.13 REST API (:8188)
#   5. comfy-free    -> POST /free to ComfyUI (:8188) to purge ROCm GTT memory
#   6. test-vllm     -> 4-way concurrent batch probe on vLLM (:8000) for live UI
#   7. widget        -> Ensure TokenWatcherWidget V5.0.1 daemon + GTK4 UI are up
#   8. clean         -> Unload Lemonade, stop vLLM, free & stop ComfyUI (0 GiB AI)
#   9. status        -> Live UMA memory (VRAM/GTT/RAM/Swap), ports, and demo paths
# ==============================================================================
set -euo pipefail

LEMONADE_URL="${TOKENWATCHER_LEMONADE_URL:-http://127.0.0.1:13305}"
PROXY_URL="${TOKENWATCHER_PROXY_URL:-http://127.0.0.1:13306}"
VLLM_URL="${VLLM_BASE_URL:-http://127.0.0.1:8000}"
COMFY_URL="${COMFY_BASE_URL:-http://127.0.0.1:8188}"

VLLM_CTL="${HOME}/.local/bin/vllm-rocm-ctl.sh"
VLLM_CONTAINER="${VLLM_CONTAINER_NAME:-vllm-rocm-gfx1151}"

COMFY_DIR="${HOME}/comfy/ComfyUI"
COMFY_PY="${COMFY_DIR}/.venv/bin/python"
COMFY_PID_FILE="/tmp/comfyui-rocm.pid"
COMFY_LOG_FILE="/tmp/comfyui-rocm.log"

WIDGET_DIR="${HOME}/data/AI-workspace/TokenWatcherWidget/Widget"
DEMO_PAYLOADS_DIR="${HOME}/Documents/AI-Samples-Payloads"
DEMO_SNOW_DIR="${HOME}/data/AI-workspace/SkiResort-Snow-Agent"

OPEN_WIDGET=true
INSTALL_BACKEND=false

for arg in "$@"; do
    case "${arg}" in
        --no-widget) OPEN_WIDGET=false ;;
        --install)   INSTALL_BACKEND=true ;;
    esac
done

read_drm_gib() {
    local metric="$1"
    local f=""
    for candidate in /sys/class/drm/card*/device/"${metric}"; do
        if [ -f "${candidate}" ]; then
            f="${candidate}"
            break
        fi
    done
    if [ -n "${f}" ]; then
        awk '{ printf "%.2f", $1 / 1073741824 }' "${f}"
    else
        echo "0.00"
    fi
}

print_memory_summary() {
    local vram_used vram_total gtt_used gtt_total ram_line swap_line
    vram_used="$(read_drm_gib mem_info_vram_used)"
    vram_total="$(read_drm_gib mem_info_vram_total)"
    gtt_used="$(read_drm_gib mem_info_gtt_used)"
    gtt_total="$(read_drm_gib mem_info_gtt_total)"
    ram_line="$(free -h | awk '/^Mem:/ {print $3 " / " $2 " (avail: " $7 ")"}')"
    swap_line="$(free -h | awk '/^Swap:/ {print $3 " / " $2}')"

    echo "=== UMA MEMORY & SWAP (gfx1151) ==="
    echo "  VRAM (BIOS Carveout) : ${vram_used} / ${vram_total} GiB"
    echo "  GTT  (ROCm / Shared) : ${gtt_used} / ${gtt_total} GiB"
    echo "  System RAM           : ${ram_line}"
    echo "  Swap                 : ${swap_line}"
}

unload_lemonade() {
    if curl -fsS --max-time 2 "${LEMONADE_URL}/api/v1/health" >/dev/null 2>&1; then
        echo "[INFO] Unloading resident models from Lemonade (${LEMONADE_URL})..."
        curl -fsS --max-time 10 -X POST "${LEMONADE_URL}/api/v1/unload" \
            -H "Content-Type: application/json" -d '{}' >/dev/null 2>&1 || true
    fi
}

stop_vllm() {
    if docker ps -a --format '{{.Names}}' 2>/dev/null | grep -qx "${VLLM_CONTAINER}"; then
        echo "[INFO] Stopping vLLM-ROCm container '${VLLM_CONTAINER}' to release GTT..."
        if [ -x "${VLLM_CTL}" ]; then
            "${VLLM_CTL}" stop >/dev/null 2>&1 || true
        else
            docker rm -f "${VLLM_CONTAINER}" >/dev/null 2>&1 || true
        fi
    fi
}

free_comfy() {
    if curl -fsS --max-time 2 "${COMFY_URL}/system_stats" >/dev/null 2>&1; then
        echo "[INFO] Sending POST /free to ComfyUI (${COMFY_URL}) to purge ROCm GTT..."
        curl -fsS --max-time 10 -X POST "${COMFY_URL}/free" \
            -H "Content-Type: application/json" \
            -d '{"unload_models": true, "free_memory": true}' >/dev/null 2>&1 || true
    fi
}

stop_comfy() {
    free_comfy
    if [ -f "${COMFY_PID_FILE}" ]; then
        local cpid
        cpid="$(cat "${COMFY_PID_FILE}" 2>/dev/null || true)"
        if [ -n "${cpid}" ] && kill -0 "${cpid}" 2>/dev/null; then
            echo "[INFO] Stopping ComfyUI process (PID ${cpid})..."
            kill "${cpid}" 2>/dev/null || true
            sleep 1
        fi
        rm -f "${COMFY_PID_FILE}"
    fi
    pkill -f "${COMFY_DIR}/main.py" 2>/dev/null || true
}

ensure_widget() {
    if ! systemctl --user is-active --quiet tokenwatcher-daemon.service 2>/dev/null; then
        echo "[INFO] Starting tokenwatcher-daemon.service..."
        systemctl --user start tokenwatcher-daemon.service || true
    fi
    if [ "${OPEN_WIDGET}" = true ] && { [ -n "${DISPLAY:-}" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; }; then
        if ! systemctl --user is-active --quiet tokenwatcher-widget.service 2>/dev/null; then
            echo "[INFO] Opening TokenWatcherWidget V5.0.1 desktop cockpit..."
            systemctl --user start tokenwatcher-widget.service || true
        fi
    fi
}

show_status() {
    print_memory_summary
    echo ""
    echo "=== ENGINE ENDPOINTS ==="
    if curl -fsS --max-time 2 "${LEMONADE_URL}/api/v1/health" >/dev/null 2>&1; then
        local loaded
        loaded="$(curl -fsS --max-time 2 "${LEMONADE_URL}/api/v1/health" | python3 -c 'import sys,json; d=json.load(sys.stdin); m=[x.get("model_name","?")+"("+x.get("backend","?")+")" for x in d.get("all_models_loaded",[])]; print(", ".join(m) if m else "idle (0 models in RAM)")' 2>/dev/null || echo "online")"
        echo "  [ONLINE]  Lemonade (:13305)        -> ${loaded}"
    else
        echo "  [OFFLINE] Lemonade (:13305)"
    fi

    if curl -fsS --max-time 2 "${PROXY_URL}/v1/models" >/dev/null 2>&1; then
        echo "  [ONLINE]  OpenCode Proxy (:13306)  -> ready for opencode CLI"
    else
        echo "  [OFFLINE] OpenCode Proxy (:13306)"
    fi

    if curl -fsS --max-time 2 "${VLLM_URL}/health" >/dev/null 2>&1; then
        local vmodel
        vmodel="$(curl -fsS --max-time 2 "${VLLM_URL}/v1/models" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d["data"][0]["id"])' 2>/dev/null || echo "online")"
        echo "  [ONLINE]  vLLM-ROCm (:8000)        -> ${vmodel}"
    else
        echo "  [OFFLINE] vLLM-ROCm (:8000)"
    fi

    if curl -fsS --max-time 2 "${COMFY_URL}/system_stats" >/dev/null 2>&1; then
        echo "  [ONLINE]  ComfyUI ROCm API (:8188) -> REST API ready (/prompt, /queue, /free)"
    else
        echo "  [OFFLINE] ComfyUI ROCm API (:8188)"
    fi

    echo ""
    echo "=== TOKENWATCHER V5.0.1 COCKPIT ==="
    echo "  tokenwatcher-daemon.service : $(systemctl --user is-active tokenwatcher-daemon.service 2>/dev/null || true)"
    echo "  tokenwatcher-widget.service : $(systemctl --user is-active tokenwatcher-widget.service 2>/dev/null || true)"

    echo ""
    echo "=== DEMO DIRECTORIES ==="
    echo "  1. Enterprise & Hybrid Demos : ${DEMO_PAYLOADS_DIR} (python3 run_demo.py --case 1|2|3 [--hybrid])"
    echo "  2. OpenCode Snow Radar v2    : ${DEMO_SNOW_DIR}/SkiResort-snow-watch-v2"
    echo "  3. ComfyUI ROCm Engine       : ${COMFY_DIR}"
    echo "  4. TokenWatcher Cockpit      : ${WIDGET_DIR}"
}

switch_vulkan() {
    echo "=== [SCENE: VULKAN] Lemonade (Vulkan RADV) + OpenCode + Flux.2 ==="
    stop_vllm
    stop_comfy
    unload_lemonade
    systemctl --user start lemonade-opencode-proxy.service 2>/dev/null || true
    ensure_widget
    sleep 1
    print_memory_summary
    echo ""
    echo "[OK] Vulkan UMA pool (16 GiB VRAM + GTT) is clean and ready."
    echo "  -> Snow Agent live coding : cd \"${DEMO_SNOW_DIR}/SkiResort-snow-watch-v2\" && opencode"
    echo "  -> Enterprise demos       : cd \"${DEMO_PAYLOADS_DIR}\" && python3 run_demo.py --case 3 --hybrid"
}

switch_lemonade_rocm() {
    echo "=== [SCENE: LEMONADE-ROCM] Lemonade Direct ROCm Backend (llamacpp:rocm) ==="
    stop_vllm
    stop_comfy
    unload_lemonade

    local rocm_state
    rocm_state="$(curl -fsS --max-time 3 "${LEMONADE_URL}/api/v1/system-info" | python3 -c 'import sys,json; d=json.load(sys.stdin); print(d.get("recipes",{}).get("llamacpp",{}).get("backends",{}).get("rocm",{}).get("state","unknown"))' 2>/dev/null || echo "unknown")"

    if [ "${rocm_state}" != "installed" ]; then
        if [ "${INSTALL_BACKEND}" = true ]; then
            echo "[INFO] Installing Lemonade native llamacpp:rocm backend..."
            lemonade backends install llamacpp:rocm
        else
            echo "[WARN] Lemonade backend 'llamacpp:rocm' is currently '${rocm_state}' (not installed)."
            echo "       To install it (~1 min): $(basename "$0") lemonade-rocm --install"
            ensure_widget
            return 0
        fi
    fi

    ensure_widget
    print_memory_summary
    echo ""
    echo "[OK] Ready to load a GGUF model explicitly on Lemonade ROCm backend:"
    echo "  curl -s -X POST ${LEMONADE_URL}/api/v1/load -H 'Content-Type: application/json' \\"
    echo "    -d '{\"model_name\":\"Gemma-4-12B-it-GGUF\",\"llamacpp_backend\":\"rocm\"}'"
}

switch_vllm() {
    echo "=== [SCENE: VLLM-ROCM] vLLM 0.35.0+strix Direct ROCm (:8000, FP8 KV + APC) ==="
    stop_comfy
    unload_lemonade

    if ! curl -fsS --max-time 2 "${VLLM_URL}/health" >/dev/null 2>&1; then
        if [ ! -x "${VLLM_CTL}" ]; then
            echo "[ERR] Controller not found or not executable: ${VLLM_CTL}" >&2
            exit 1
        fi
        "${VLLM_CTL}" start
        echo -n "[INFO] Waiting for vLLM EngineCore & HIP Graphs on ${VLLM_URL}/health "
        for _ in $(seq 1 45); do
            if curl -fsS --max-time 2 "${VLLM_URL}/health" >/dev/null 2>&1; then
                echo " [ONLINE]"
                break
            fi
            echo -n "."
            sleep 2
        done
        echo ""
    else
        echo "[INFO] vLLM-ROCm is already online on ${VLLM_URL}."
    fi

    ensure_widget
    print_memory_summary
    echo ""
    echo "[OK] vLLM-ROCm ready. Run concurrent batch demo with: $(basename "$0") test-vllm"
}

test_vllm_batch() {
    if ! curl -fsS --max-time 2 "${VLLM_URL}/health" >/dev/null 2>&1; then
        echo "[ERR] vLLM-ROCm is offline on ${VLLM_URL}. Run '$(basename "$0") vllm' first." >&2
        exit 1
    fi
    echo "[INFO] Firing 4 concurrent requests to vLLM (:8000) to showcase Continuous Batching + FP8 APC..."
    python3 - "${VLLM_URL}" <<'PY'
import concurrent.futures, json, sys, time, urllib.request

base = sys.argv[1]
with urllib.request.urlopen(f"{base}/v1/models", timeout=5) as r:
    model = json.loads(r.read().decode())["data"][0]["id"]

shared_prefix = (
    "You are a senior AMD Strix Halo system architect. "
    "Reference architecture: Ryzen AI Max+ PRO 395, Radeon 8060S gfx1151, 40 RDNA 3.5 CUs, "
    "256-bit LPDDR5X-8000 unified memory subsystem at 256 GB/s, vLLM PagedAttention FP8 KV cache. "
)
questions = [
    "Explain in 3 concise bullet points why Continuous Batching outperforms serial queuing.",
    "Explain in 3 concise bullet points how FP8 KV Cache doubles concurrency on 256 GB/s UMA.",
    "Explain in 3 concise bullet points how Automatic Prefix Caching lowers Time-To-First-Token.",
    "Explain in 3 concise bullet points why HIP Decode Graphs reduce CPU launch overhead.",
]

def call_one(idx_q):
    idx, q = idx_q
    t0 = time.perf_counter()
    payload = json.dumps({
        "model": model,
        "messages": [
            {"role": "system", "content": shared_prefix},
            {"role": "user", "content": q},
        ],
        "max_tokens": 140,
        "temperature": 0.2,
    }).encode()
    req = urllib.request.Request(f"{base}/v1/chat/completions", data=payload, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=60) as resp:
        data = json.loads(resp.read().decode())
    dt = time.perf_counter() - t0
    usage = data.get("usage", {})
    ctoks = usage.get("completion_tokens", 0)
    ptoks = usage.get("prompt_tokens", 0)
    return idx, ptoks, ctoks, dt

t_start = time.perf_counter()
with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
    results = list(ex.map(call_one, enumerate(questions, 1)))
wall = time.perf_counter() - t_start
total_gen = sum(r[2] for r in results)
for idx, ptoks, ctoks, dt in sorted(results):
    print(f"  [Stream #{idx}] prompt={ptoks} tok | generated={ctoks} tok | latency={dt:.2f}s")
print(f"[OK] Aggregate parallel decode: {total_gen} tokens in {wall:.2f}s ({total_gen/wall:.1f} tok/s total throughput)")
PY
}

switch_comfy() {
    echo "=== [SCENE: COMFYUI-ROCM] ComfyUI Native ROCm 7.13 REST API (:8188) ==="
    stop_vllm
    unload_lemonade

    if ! curl -fsS --max-time 2 "${COMFY_URL}/system_stats" >/dev/null 2>&1; then
        if [ ! -x "${COMFY_PY}" ]; then
            echo "[ERR] ComfyUI Python venv not found at ${COMFY_PY}" >&2
            exit 1
        fi
        echo "[INFO] Launching ComfyUI ROCm (gfx1151) on ${COMFY_URL} (logs: ${COMFY_LOG_FILE})..."
        (
            cd "${COMFY_DIR}"
            TORCH_ROCM_AOTRITON_ENABLE_EXPERIMENTAL=1 \
            nohup "${COMFY_PY}" "${COMFY_DIR}/main.py" \
                --listen 127.0.0.1 \
                --port 8188 \
                >"${COMFY_LOG_FILE}" 2>&1 &
            echo $! >"${COMFY_PID_FILE}"
        )
        echo -n "[INFO] Waiting for ComfyUI HTTP server on ${COMFY_URL}/system_stats "
        for _ in $(seq 1 30); do
            if curl -fsS --max-time 2 "${COMFY_URL}/system_stats" >/dev/null 2>&1; then
                echo " [ONLINE]"
                break
            fi
            echo -n "."
            sleep 1
        done
        echo ""
    else
        echo "[INFO] ComfyUI is already online on ${COMFY_URL}."
    fi

    ensure_widget
    print_memory_summary
    echo ""
    echo "[OK] ComfyUI REST API online:"
    echo "  -> Web UI & API : ${COMFY_URL}"
    echo "  -> System stats : curl -s ${COMFY_URL}/system_stats | jq ."
    echo "  -> Purge GTT    : $(basename "$0") comfy-free"
}

clean_all() {
    echo "=== [CLEAN] Releasing all AI models from VRAM & GTT ==="
    unload_lemonade
    stop_vllm
    stop_comfy
    sleep 1
    print_memory_summary
    echo "[OK] All inference engines unloaded/stopped."
}

ACTION="${1:-status}"

case "${ACTION}" in
    status)
        show_status
        ;;
    vulkan|opencode)
        switch_vulkan
        ;;
    lemonade-rocm)
        switch_lemonade_rocm
        ;;
    vllm)
        switch_vllm
        ;;
    test-vllm)
        test_vllm_batch
        ;;
    comfy)
        switch_comfy
        ;;
    comfy-free)
        free_comfy
        sleep 1
        print_memory_summary
        ;;
    widget)
        ensure_widget
        systemctl --user status tokenwatcher-daemon.service tokenwatcher-widget.service --no-pager | head -n 20 || true
        ;;
    clean|stop-all)
        clean_all
        ;;
    *)
        echo "Usage: $(basename "$0") {status|vulkan|lemonade-rocm|vllm|test-vllm|comfy|comfy-free|widget|clean} [--no-widget] [--install]"
        exit 1
        ;;
esac
