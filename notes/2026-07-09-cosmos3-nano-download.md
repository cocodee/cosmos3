# Cosmos3-Nano model download notes

Date: 2026-07-09

## Result

- Docker image already present: `vllm/vllm-omni:cosmos3`
- Image ID: `f3c5c421d896`
- Image size: `27GB`
- Downloaded model: `nvidia/Cosmos3-Nano`
- Hugging Face cache root: `/root/data1/kdi/huggingface`
- Snapshot path:
  `/root/data1/kdi/huggingface/hub/models--nvidia--Cosmos3-Nano/snapshots/fea6e03ac3d7884b4105ed8ee79fc480fca70965`
- Downloaded files: `67`
- Cache size after download: about `33G`
- Incomplete files after download: none

## Environment

- Host has Docker and NVIDIA runtime available.
- GPUs detected earlier: 8 x NVIDIA H100 80GB HBM3.
- The default Hugging Face cache under `~/.cache/huggingface` is on the root filesystem, which had limited free space.
- The model was downloaded to `/root/data1/kdi/huggingface` to avoid filling the root filesystem.

## Important issues found

- Containers could not reach `huggingface.co` through default Docker bridge networking.
- The host could reach Hugging Face through a local proxy at `127.0.0.1:7890`.
- The working container setup needed both:
  - `--network host`
  - HTTP/HTTPS proxy environment variables passed into the container
- `ALL_PROXY=socks5://127.0.0.1:7890` caused Python `huggingface_hub` to fail because the image lacked the `socksio` dependency.
- The fix was to pass `HTTP_PROXY` and `HTTPS_PROXY`, but clear `ALL_PROXY` and `all_proxy`.
- Multi-worker download was unstable through the proxy, so the final successful download used `--max-workers 1`.

## Successful download command

```bash
docker run --rm --network host \
  -e HF_HOME=/data/hf \
  -e HTTP_PROXY="$HTTP_PROXY" \
  -e HTTPS_PROXY="$HTTPS_PROXY" \
  -e http_proxy="$http_proxy" \
  -e https_proxy="$https_proxy" \
  -e ALL_PROXY= \
  -e all_proxy= \
  -e NO_PROXY="$NO_PROXY" \
  -e no_proxy="$no_proxy" \
  -v /root/data1/kdi/huggingface:/data/hf \
  vllm/vllm-omni:cosmos3 \
  hf download nvidia/Cosmos3-Nano --max-workers 1
```

## Verification commands used

```bash
du -sh /root/data1/kdi/huggingface

find /root/data1/kdi/huggingface/hub/models--nvidia--Cosmos3-Nano/snapshots/fea6e03ac3d7884b4105ed8ee79fc480fca70965 \
  -maxdepth 2 \( -type f -o -type l \) | wc -l

find /root/data1/kdi/huggingface/hub/models--nvidia--Cosmos3-Nano/blobs \
  -name '*.incomplete' -print
```

Observed verification:

- `du -sh /root/data1/kdi/huggingface` returned about `33G`.
- Snapshot file count returned `67`.
- No `.incomplete` files were found.

## Use this cache for later vLLM runs

When starting Cosmos3-Nano with Docker, mount this cache and set `HF_HOME`:

```bash
-v /root/data1/kdi/huggingface:/data/hf \
-e HF_HOME=/data/hf
```

If the container needs internet access, also use the same network/proxy pattern:

```bash
--network host \
-e HTTP_PROXY="$HTTP_PROXY" \
-e HTTPS_PROXY="$HTTPS_PROXY" \
-e http_proxy="$http_proxy" \
-e https_proxy="$https_proxy" \
-e ALL_PROXY= \
-e all_proxy=
```

## Docker service run and generator test

Date: 2026-07-09

Service container:

- Name: `cosmos3-nano-generator`
- Image: `vllm/vllm-omni:cosmos3`
- Model: `nvidia/Cosmos3-Nano`
- API URL: `http://localhost:8000`
- GPU used: `0`
- Model cache mount: `/root/data1/kdi/huggingface:/data/hf`
- `HF_HOME`: `/data/hf`
- Guardrails: disabled with `/tmp/cosmos3_no_guardrails.yaml`
- Observed GPU 0 memory after startup: about `35.5GB`

Startup command:

```bash
docker rm -f cosmos3-nano-generator >/dev/null 2>&1 || true
docker run -d --name cosmos3-nano-generator \
  --runtime nvidia --gpus '"device=0"' \
  --network host \
  --ipc=host \
  -e HF_HOME=/data/hf \
  -e HTTP_PROXY="$HTTP_PROXY" -e HTTPS_PROXY="$HTTPS_PROXY" \
  -e http_proxy="$http_proxy" -e https_proxy="$https_proxy" \
  -e ALL_PROXY= -e all_proxy= \
  -e NO_PROXY="$NO_PROXY" -e no_proxy="$no_proxy" \
  -v /root/data1/kdi/huggingface:/data/hf \
  -v /root/data1/kdi/workspace/cosmos3:/workspace \
  -v /tmp/cosmos3_no_guardrails.yaml:/tmp/cosmos3_no_guardrails.yaml:ro \
  vllm/vllm-omni:cosmos3 \
  vllm serve nvidia/Cosmos3-Nano \
    --omni \
    --model-class-name Cosmos3OmniDiffusersPipeline \
    --allowed-local-media-path / \
    --deploy-config /tmp/cosmos3_no_guardrails.yaml \
    --port 8000 \
    --init-timeout 1800
```

Ready signal from logs:

```text
Application startup complete.
```

Useful startup observations:

- The service loaded weights from the mounted cache.
- Log line observed: `Time spent downloading weights for nvidia/Cosmos3-Nano: 1.138233 seconds`.
- Model loading took about `30.2400 GiB`.
- Worker GPU memory after model loading was about `31.17 GiB`.
- The API exposed `/v1/images/generations`, `/v1/videos/sync`, and related Omni routes.

Basic checks:

```bash
curl -sS http://localhost:8000/health
curl -sS http://localhost:8000/v1/models
```

`/v1/models` returned `nvidia/Cosmos3-Nano`.

### Text-to-image test

Command:

```bash
curl -sS -X POST http://localhost:8000/v1/images/generations \
  -H 'Content-Type: application/json' \
  -d '{
    "model":"nvidia/Cosmos3-Nano",
    "prompt":"A small warehouse robot moves a blue box across a clean floor.",
    "size":"320x192",
    "n":1,
    "response_format":"b64_json",
    "extra_args":{"guardrails":false,"use_resolution_template":false}
  }' \
  -o cosmos3_t2i_output.json
```

Result:

- `cosmos3_t2i_output.json`: about `241K`
- `cosmos3_t2i_output.png`: about `181K`
- Request succeeded with HTTP 200.

### Text-to-video test

Command:

```bash
curl -sS -X POST http://localhost:8000/v1/videos/sync \
  --form-string "prompt=A small warehouse robot moves a blue box across a clean floor." \
  --form-string "negative_prompt=blurry, distorted, low quality" \
  --form-string "size=320x192" \
  --form-string "num_frames=17" \
  --form-string "fps=8" \
  --form-string "num_inference_steps=4" \
  --form-string "guidance_scale=4.0" \
  --form-string "flow_shift=10.0" \
  --form-string "seed=0" \
  --form-string 'extra_params={"guardrails":false,"use_resolution_template":false,"use_duration_template":false}' \
  -o cosmos3_t2v_output.mp4
```

Result:

- Output: `cosmos3_t2v_output.mp4`
- Size: about `107K`
- Codec: `h264`
- Resolution: `320x192`
- FPS: `8`
- Duration: `2.125s`
- Frames: `17`
- Request succeeded with HTTP 200.

### Image-to-video test

Input image: `cosmos3_t2i_output.png`

Command:

```bash
curl -sS -X POST http://localhost:8000/v1/videos/sync \
  --form-string "prompt=The warehouse robot starts from the provided image and gently drives forward with the blue box." \
  --form-string "negative_prompt=blurry, distorted, low quality" \
  --form-string "size=320x192" \
  --form-string "num_frames=17" \
  --form-string "fps=8" \
  --form-string "num_inference_steps=4" \
  --form-string "guidance_scale=4.0" \
  --form-string "flow_shift=10.0" \
  --form-string "seed=1" \
  --form-string 'extra_params={"guardrails":false,"use_resolution_template":false,"use_duration_template":false}' \
  -F "input_reference=@cosmos3_t2i_output.png;type=image/png" \
  -o cosmos3_i2v_output.mp4
```

Result:

- Output: `cosmos3_i2v_output.mp4`
- Size: about `127K`
- Codec: `h264`
- Resolution: `320x192`
- FPS: `8`
- Duration: `2.125s`
- Frames: `17`
- Request succeeded with HTTP 200.

Generated test files:

```text
cosmos3_t2i_output.json
cosmos3_t2i_output.png
cosmos3_t2v_output.mp4
cosmos3_i2v_output.mp4
```

Stop service:

```bash
docker stop cosmos3-nano-generator
```

Script usage documentation:

```text
notes/cosmos3_generator_test_script.md
```
