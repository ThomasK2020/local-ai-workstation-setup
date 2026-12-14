#!/usr/bin/env bash
# ==============================================================================
# VLLM-ROCM CONTROLLER FOR AMD STRIX HALO (gfx1151 / Radeon 8060S)
# ==============================================================================
# Manages the direct Docker deployment of kyuz0/vllm-therock-gfx1151 on :8000
# with host networking, unlimited memlock, bounded Docker JSON logs, FP8 KV
# cache, Automatic Prefix Caching (APC), Chunked Prefill, and instant rollback.
# ==============================================================================
set -euo pipefail

CONTAINER_NAME="${VLLM_CONTAINER_NAME:-vllm-rocm-gfx1151}"
IMAGE_NAME="${VLLM_IMAGE:-kyuz0/vllm-therock-gfx1151:latest}"
BIND_HOST="${VLLM_HOST:-127.0.0.1}"
BIND_PORT="${VLLM_PORT:-8000}"
MODEL_14B="${VLLM_MODEL:-Qwen/Qwen3-14B-AWQ}"
MODEL_30B="${VLLM_MODEL_30B:-Qwen/Qwen3-Coder-30B-A3B-Instruct-AWQ}"
GPU_MEM_UTIL="${VLLM_GPU_MEM_UTIL:-0.85}"
KV_DTYPE="${VLLM_KV_DTYPE:-fp8}"

resolve_device_gids() {
    VIDEO_GID="$(stat -c '%g' /dev/dri/card1 2>/dev/null || stat -c '%g' /dev/dri/card0 2>/dev/null || echo 44)"
    RENDER_GID="$(stat -c '%g' /dev/kfd 2>/dev/null || stat -c '%g' /dev/dri/renderD128 2>/dev/null || echo 990)"
}

get_gtt_total_gib() {
    local gtt_file=""
    for f in /sys/class/drm/card*/device/mem_info_gtt_total; do
        if [ -f "$f" ]; then
            gtt_file="$f"
            break
        fi
    done
    if [ -n "${gtt_file}" ]; then
        awk '{ printf "%.2f", $1 / 1073741824 }' "${gtt_file}"
    else
        echo "0.00"
    fi
}

ensure_cache_dirs() {
    mkdir -p "${HOME}/.cache/huggingface" "${HOME}/.cache/triton" "${HOME}/.cache/vllm" "${HOME}/.cache/xdg-config" "${HOME}/.aiter"
}

start_optimized() {
    local model="$1"
    local max_len="$2"
    local extra_flags=("${@:3}")

    resolve_device_gids
    ensure_cache_dirs

    echo "[INFO] Stopping existing container '${CONTAINER_NAME}' (if any)..."
    docker rm -f "${CONTAINER_NAME}" >/dev/null 2>&1 || true

    echo "[INFO] Starting '${CONTAINER_NAME}' on ${BIND_HOST}:${BIND_PORT} (model=${model}, ctx=${max_len}, kv=${KV_DTYPE})..."
    docker run -d \
        --name "${CONTAINER_NAME}" \
        --network host \
        --ipc=host \
        --user "$(id -u):$(id -g)" \
        --device=/dev/kfd \
        --device=/dev/dri \
        --group-add "${VIDEO_GID}" \
        --group-add "${RENDER_GID}" \
        --security-opt seccomp=unconfined \
        --security-opt label=disable \
        --ulimit memlock=-1:-1 \
        --log-driver json-file \
        --log-opt max-size=50m \
        --log-opt max-file=3 \
        -e USER="${USER:-$(id -un)}" \
        -e LOGNAME="${USER:-$(id -un)}" \
        -e HOME="${HOME}" \
        -e HF_HOME="${HOME}/.cache/huggingface" \
        -e TRITON_CACHE_DIR="${HOME}/.cache/triton" \
        -e VLLM_CACHE_ROOT="${HOME}/.cache/vllm" \
        -e XDG_CONFIG_HOME="${HOME}/.cache/xdg-config" \
        -e VLLM_NO_USAGE_STATS=1 \
        -e VLLM_ROCM_USE_AITER=0 \
        -e VLLM_ROCM_USE_AITER_LINEAR=0 \
        -v "${HOME}/.cache:${HOME}/.cache" \
        -v "${HOME}/.aiter:${HOME}/.aiter" \
        "${IMAGE_NAME}" \
        vllm serve "${model}" \
            --host "${BIND_HOST}" \
            --port "${BIND_PORT}" \
            --tensor-parallel-size 1 \
            --gpu-memory-utilization "${GPU_MEM_UTIL}" \
            --max-model-len "${max_len}" \
            --max-num-seqs 16 \
            --dtype auto \
            --kv-cache-dtype "${KV_DTYPE}" \
            --compilation-config '{"mode":0,"cudagraph_mode":"FULL_DECODE_ONLY"}' \
            --enable-prefix-caching \
            --enable-chunked-prefill \
            --generation-config vllm \
            --attention-backend TRITON_ATTN \
            --enable-auto-tool-choice \
            --tool-call-parser hermes \
            --reasoning-parser qwen3 \
            --disable-uvicorn-access-log \
            "${extra_flags[@]+"${extra_flags[@]}"}"
}

rollback_baseline() {
    resolve_device_gids
    ensure_cache_dirs

    echo "[INFO] Rolling back '${CONTAINER_NAME}' to pre-tuning baseline configuration..."
    docker rm -f "${CONTAINER_NAME}" >/dev/null 2>&1 || true

    docker run -d \
        --name "${CONTAINER_NAME}" \
        -p "127.0.0.1:${BIND_PORT}:8000" \
        --ipc=host \
        --user "$(id -u):$(id -g)" \
        --device=/dev/kfd \
        --device=/dev/dri \
        --group-add "${VIDEO_GID}" \
        --group-add "${RENDER_GID}" \
        --security-opt seccomp=unconfined \
        --security-opt label=disable \
        -e USER="${USER:-$(id -un)}" \
        -e LOGNAME="${USER:-$(id -un)}" \
        -e HOME="${HOME}" \
        -e HF_HOME="${HOME}/.cache/huggingface" \
        -e TRITON_CACHE_DIR="${HOME}/.cache/triton" \
        -e VLLM_ROCM_USE_AITER=0 \
        -e VLLM_ROCM_USE_AITER_LINEAR=0 \
        -v "${HOME}/.cache:${HOME}/.cache" \
        -v "${HOME}/.aiter:${HOME}/.aiter" \
        "${IMAGE_NAME}" \
        vllm serve "${MODEL_14B}" \
            --host 0.0.0.0 \
            --port 8000 \
            --tensor-parallel-size 1 \
            --max-num-seqs 16 \
            --max-model-len 32768 \
            --gpu-memory-utilization 0.85 \
            --dtype auto \
            --enforce-eager \
            --attention-backend TRITON_ATTN \
            --enable-auto-tool-choice \
            --tool-call-parser hermes \
            --reasoning-parser qwen3
    echo "[OK] Baseline container restored."
}

show_status() {
    echo "=== Host KFD / GTT Ceiling ==="
    echo "GTT Total: $(get_gtt_total_gib) GiB"
    echo "=== Docker Container Status ==="
    docker ps -a --filter "name=^/${CONTAINER_NAME}$"
    echo "=== HTTP Health (${BIND_HOST}:${BIND_PORT}) ==="
    if curl -fsS --max-time 2 "http://${BIND_HOST}:${BIND_PORT}/health" >/dev/null 2>&1; then
        echo "[ONLINE] http://${BIND_HOST}:${BIND_PORT}/v1/models:"
        curl -fsS --max-time 2 "http://${BIND_HOST}:${BIND_PORT}/v1/models"
        echo ""
    else
        echo "[OFFLINE or STARTING] http://${BIND_HOST}:${BIND_PORT}/health"
    fi
}

ACTION="${1:-status}"
shift || true

case "${ACTION}" in
    start)
        start_optimized "${MODEL_14B}" "${VLLM_MAX_LEN:-32768}" "$@"
        ;;
    start-eager)
        start_optimized "${MODEL_14B}" "${VLLM_MAX_LEN:-32768}" --enforce-eager "$@"
        ;;
    start-30b)
        GTT_GIB="$(get_gtt_total_gib)"
        if awk "BEGIN { exit !(${GTT_GIB} < 32.0) }"; then
            echo "[ERR] Current ROCm GTT ceiling is ${GTT_GIB} GiB (< 32 GiB required for 30B AWQ 64k)." >&2
            echo "[ERR] Apply GRUB GTT tuning (strixhalo-rocm-grub-tuning.sh --apply) and reboot first." >&2
            exit 1
        fi
        start_optimized "${MODEL_30B}" "${VLLM_MAX_LEN:-65536}" "$@"
        ;;
    stop)
        docker rm -f "${CONTAINER_NAME}"
        ;;
    rollback)
        rollback_baseline
        ;;
    logs)
        docker logs -f --tail 80 "${CONTAINER_NAME}"
        ;;
    status)
        show_status
        ;;
    *)
        echo "Usage: $(basename "$0") {start|start-eager|start-30b|stop|status|logs|rollback} [extra vllm args...]"
        exit 1
        ;;
esac
