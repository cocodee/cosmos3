#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  scripts/cosmos3_generator_test.sh [options]

Runs Cosmos3-Nano Omni generator tests through vLLM-Omni Docker.

Common options:
  --mode MODE              t2i, t2v, i2v, or all. Default: all
  --prompt TEXT            Positive prompt.
  --negative-prompt TEXT   Negative prompt. Default: "blurry, distorted, low quality"
  --size WIDTHxHEIGHT      Output size. Default: 832x480
  --steps N                Diffusion inference steps. Default: 35
  --seed N                 Seed. Default: 0
  --output-dir DIR         Output directory. Default: current directory
  --prefix NAME            Output filename prefix. Default: cosmos3

Video options:
  --frames N               Number of video frames. Default: 49
  --fps N                  Video FPS. Default: 16
  --guidance N             Guidance scale. Default: 6.0
  --flow-shift N           Flow shift. Default: 10.0
  --input-image PATH       Input image for i2v. In --mode all, t2i output is used.

Docker/server options:
  --gpu-id ID              GPU device ID passed to Docker. Default: 0
  --cpuset-cpus LIST       Optional Docker CPU set, for example "0-15" or "0,2,4".
  --cpu-id LIST            Alias for --cpuset-cpus.
  --port N                 Server port. Default: 8000
  --container-name NAME    Docker container name. Default: cosmos3-nano-generator
  --cache-dir DIR          HF cache on host. Default: /root/data1/kdi/huggingface
  --workspace DIR          Workspace mount. Default: current physical directory
  --image IMAGE            Docker image. Default: vllm/vllm-omni:cosmos3
  --model MODEL            HF model ID. Default: nvidia/Cosmos3-Nano
  --no-start-server        Do not start Docker; only call an existing server.
  --restart-server         Recreate the Docker server container before testing.
  --keep-server            Leave server running after tests. Default: true

Examples:
  scripts/cosmos3_generator_test.sh --mode t2i --size 832x480 --gpu-id 0 \
    --prompt "A realistic warehouse robot carrying a blue box."

  scripts/cosmos3_generator_test.sh --mode t2v --size 832x480 --frames 49 \
    --steps 20 --gpu-id 2 --cpuset-cpus 0-15

  scripts/cosmos3_generator_test.sh --mode i2v --input-image ./input.png \
    --prompt "The robot drives forward." --size 832x480
EOF
}

MODE="all"
PROMPT="A high quality cinematic view of a small autonomous warehouse robot carrying a blue plastic storage box across a clean modern logistics floor. Bright industrial lighting, detailed shelves in the background, realistic materials, sharp focus, natural perspective, physically plausible robot design, no text or watermark."
NEGATIVE_PROMPT="blurry, distorted, low quality"
SIZE="832x480"
FRAMES="49"
FPS="16"
STEPS="35"
GUIDANCE="6.0"
FLOW_SHIFT="10.0"
SEED="0"
GPU_ID="0"
CPUSET_CPUS=""
PORT="8000"
CONTAINER_NAME="cosmos3-nano-generator"
CACHE_DIR="/root/data1/kdi/huggingface"
WORKSPACE="$(pwd -P)"
IMAGE="vllm/vllm-omni:cosmos3"
MODEL="nvidia/Cosmos3-Nano"
OUTPUT_DIR="$(pwd -P)"
PREFIX="cosmos3"
INPUT_IMAGE=""
START_SERVER="1"
RESTART_SERVER="0"
KEEP_SERVER="1"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode) MODE="$2"; shift 2 ;;
    --prompt) PROMPT="$2"; shift 2 ;;
    --negative-prompt) NEGATIVE_PROMPT="$2"; shift 2 ;;
    --size) SIZE="$2"; shift 2 ;;
    --frames) FRAMES="$2"; shift 2 ;;
    --fps) FPS="$2"; shift 2 ;;
    --steps) STEPS="$2"; shift 2 ;;
    --guidance) GUIDANCE="$2"; shift 2 ;;
    --flow-shift) FLOW_SHIFT="$2"; shift 2 ;;
    --seed) SEED="$2"; shift 2 ;;
    --gpu-id) GPU_ID="$2"; shift 2 ;;
    --cpuset-cpus|--cpu-id) CPUSET_CPUS="$2"; shift 2 ;;
    --port) PORT="$2"; shift 2 ;;
    --container-name) CONTAINER_NAME="$2"; shift 2 ;;
    --cache-dir) CACHE_DIR="$2"; shift 2 ;;
    --workspace) WORKSPACE="$2"; shift 2 ;;
    --image) IMAGE="$2"; shift 2 ;;
    --model) MODEL="$2"; shift 2 ;;
    --output-dir) OUTPUT_DIR="$2"; shift 2 ;;
    --prefix) PREFIX="$2"; shift 2 ;;
    --input-image) INPUT_IMAGE="$2"; shift 2 ;;
    --no-start-server) START_SERVER="0"; shift ;;
    --restart-server) RESTART_SERVER="1"; shift ;;
    --keep-server) KEEP_SERVER="1"; shift ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

case "$MODE" in
  t2i|t2v|i2v|all) ;;
  *) echo "Invalid --mode: $MODE" >&2; exit 2 ;;
esac

if [[ ! "$SIZE" =~ ^[0-9]+x[0-9]+$ ]]; then
  echo "Invalid --size '$SIZE'. Expected WIDTHxHEIGHT." >&2
  exit 2
fi

mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd -P)"

API_BASE="http://localhost:${PORT}"
GUARDRAIL_CONFIG="/tmp/cosmos3_no_guardrails.yaml"

ensure_guardrail_config() {
  if [[ -f "$GUARDRAIL_CONFIG" ]]; then
    return
  fi
  cat >"$GUARDRAIL_CONFIG" <<'EOF'
async_chunk: false
stages:
  - stage_id: 0
    max_num_seqs: 1
    enforce_eager: true
    trust_remote_code: true
    model_class_name: Cosmos3OmniDiffusersPipeline
    model_config:
      guardrails: false
      offload_guardrail_models: false
EOF
}

healthy() {
  curl -fsS "${API_BASE}/health" >/dev/null 2>&1
}

wait_for_server() {
  local deadline=$((SECONDS + 1800))
  while (( SECONDS < deadline )); do
    if healthy; then
      return 0
    fi
    if ! docker ps --filter "name=^/${CONTAINER_NAME}$" --format '{{.Names}}' | grep -qx "$CONTAINER_NAME"; then
      echo "Container exited before server became healthy." >&2
      docker logs --tail 200 "$CONTAINER_NAME" >&2 || true
      return 1
    fi
    sleep 5
  done
  echo "Timed out waiting for ${API_BASE}/health" >&2
  docker logs --tail 200 "$CONTAINER_NAME" >&2 || true
  return 1
}

start_server() {
  ensure_guardrail_config

  if [[ "$RESTART_SERVER" == "1" ]]; then
    docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true
  fi

  if healthy; then
    echo "Server already healthy at ${API_BASE}"
    return
  fi

  if docker ps --filter "name=^/${CONTAINER_NAME}$" --format '{{.Names}}' | grep -qx "$CONTAINER_NAME"; then
    echo "Container ${CONTAINER_NAME} is running but health check is not ready; waiting..."
    wait_for_server
    return
  fi

  docker rm -f "$CONTAINER_NAME" >/dev/null 2>&1 || true

  local docker_args=(
    run -d
    --name "$CONTAINER_NAME"
    --runtime nvidia
    --gpus "\"device=${GPU_ID}\""
    --network host
    --ipc=host
    -e HF_HOME=/data/hf
    -e "HTTP_PROXY=${HTTP_PROXY:-}"
    -e "HTTPS_PROXY=${HTTPS_PROXY:-}"
    -e "http_proxy=${http_proxy:-}"
    -e "https_proxy=${https_proxy:-}"
    -e ALL_PROXY=
    -e all_proxy=
    -e "NO_PROXY=${NO_PROXY:-}"
    -e "no_proxy=${no_proxy:-}"
    -v "${CACHE_DIR}:/data/hf"
    -v "${WORKSPACE}:/workspace"
    -v "${GUARDRAIL_CONFIG}:${GUARDRAIL_CONFIG}:ro"
  )

  if [[ -n "$CPUSET_CPUS" ]]; then
    docker_args+=(--cpuset-cpus "$CPUSET_CPUS")
  fi

  docker_args+=(
    "$IMAGE"
    vllm serve "$MODEL"
    --omni
    --model-class-name Cosmos3OmniDiffusersPipeline
    --allowed-local-media-path /
    --deploy-config "$GUARDRAIL_CONFIG"
    --port "$PORT"
    --init-timeout 1800
  )

  echo "Starting ${CONTAINER_NAME} on GPU ${GPU_ID}..."
  docker "${docker_args[@]}" >/dev/null
  wait_for_server
}

decode_image_json() {
  local json_path="$1"
  local png_path="$2"
  python - "$json_path" "$png_path" <<'PY'
import base64
import json
import pathlib
import sys

json_path = pathlib.Path(sys.argv[1])
png_path = pathlib.Path(sys.argv[2])
data = json.loads(json_path.read_text())
if "error" in data:
    raise SystemExit(f"API error: {data['error']}")
item = data["data"][0]
b64 = item.get("b64_json") or item.get("url", "")
if b64.startswith("data:"):
    b64 = b64.split(",", 1)[1]
png_path.write_bytes(base64.b64decode(b64))
print(f"Wrote {png_path} ({png_path.stat().st_size} bytes)")
PY
}

run_t2i() {
  local json_path="${OUTPUT_DIR}/${PREFIX}_t2i_${SIZE}.json"
  local png_path="${OUTPUT_DIR}/${PREFIX}_t2i_${SIZE}.png"
  local body
  body="$(mktemp)"
  python - "$MODEL" "$PROMPT" "$SIZE" >"$body" <<'PY'
import json
import sys

model, prompt, size = sys.argv[1:4]
print(json.dumps({
    "model": model,
    "prompt": prompt,
    "size": size,
    "n": 1,
    "response_format": "b64_json",
    "extra_args": {
        "guardrails": False,
        "use_resolution_template": True,
    },
}))
PY

  echo "Running text-to-image -> ${png_path}"
  curl -fsS -X POST "${API_BASE}/v1/images/generations" \
    -H 'Content-Type: application/json' \
    --data-binary "@${body}" \
    -o "$json_path"
  rm -f "$body"
  decode_image_json "$json_path" "$png_path"
  GENERATED_T2I="$png_path"
}

run_video_request() {
  local output_path="$1"
  local seed="$2"
  shift 2

  curl -fsS -X POST "${API_BASE}/v1/videos/sync" \
    --form-string "prompt=${PROMPT}" \
    --form-string "negative_prompt=${NEGATIVE_PROMPT}" \
    --form-string "size=${SIZE}" \
    --form-string "num_frames=${FRAMES}" \
    --form-string "fps=${FPS}" \
    --form-string "num_inference_steps=${STEPS}" \
    --form-string "guidance_scale=${GUIDANCE}" \
    --form-string "flow_shift=${FLOW_SHIFT}" \
    --form-string "seed=${seed}" \
    --form-string 'extra_params={"guardrails":false,"use_resolution_template":true,"use_duration_template":true}' \
    "$@" \
    -o "$output_path"

  python - "$output_path" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1])
header = p.read_bytes()[:16]
if b"ftyp" not in header:
    raise SystemExit(f"{p} does not look like an MP4 file; header={header!r}")
print(f"Wrote {p} ({p.stat().st_size} bytes)")
PY

  if command -v ffprobe >/dev/null 2>&1; then
    ffprobe -v error -select_streams v:0 \
      -show_entries stream=codec_name,width,height,nb_frames,duration,r_frame_rate \
      -of default=nw=1 "$output_path" || true
  fi
}

run_t2v() {
  local output_path="${OUTPUT_DIR}/${PREFIX}_t2v_${SIZE}_${FRAMES}f.mp4"
  echo "Running text-to-video -> ${output_path}"
  run_video_request "$output_path" "$SEED"
}

run_i2v() {
  local image_path="$INPUT_IMAGE"
  if [[ -z "$image_path" ]]; then
    image_path="${GENERATED_T2I:-}"
  fi
  if [[ -z "$image_path" || ! -f "$image_path" ]]; then
    echo "i2v requires --input-image, or run --mode all so t2i can provide one." >&2
    exit 2
  fi

  local output_path="${OUTPUT_DIR}/${PREFIX}_i2v_${SIZE}_${FRAMES}f.mp4"
  echo "Running image-to-video from ${image_path} -> ${output_path}"
  run_video_request "$output_path" "$((SEED + 1))" \
    -F "input_reference=@${image_path};type=image/png"
}

cleanup() {
  if [[ "$KEEP_SERVER" != "1" ]]; then
    docker stop "$CONTAINER_NAME" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

if [[ "$START_SERVER" == "1" ]]; then
  start_server
elif ! healthy; then
  echo "Server is not healthy at ${API_BASE}, and --no-start-server was set." >&2
  exit 1
fi

curl -fsS "${API_BASE}/v1/models" >/dev/null

GENERATED_T2I=""
case "$MODE" in
  t2i)
    run_t2i
    ;;
  t2v)
    run_t2v
    ;;
  i2v)
    run_i2v
    ;;
  all)
    run_t2i
    run_t2v
    run_i2v
    ;;
esac

echo "Done. Outputs are in ${OUTPUT_DIR}"
