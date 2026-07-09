# Cosmos3 Generator test script

This note documents `scripts/cosmos3_generator_test.sh`.

The script starts or reuses a Dockerized vLLM-Omni Cosmos3-Nano service, then runs text-to-image, text-to-video, image-to-video, or all generator tests.

## Location

```text
scripts/cosmos3_generator_test.sh
```

## Defaults

- Docker image: `vllm/vllm-omni:cosmos3`
- Model: `nvidia/Cosmos3-Nano`
- API port: `8000`
- Container name: `cosmos3-nano-generator`
- Hugging Face cache: `/root/data1/kdi/huggingface`
- Workspace mount: current physical directory
- GPU: `0`
- Output directory: current directory
- Mode: `all`
- Resolution: `832x480`
- Video frames: `49`
- Video FPS: `16`
- Diffusion steps: `35`
- Guidance scale: `6.0`
- Flow shift: `10.0`
- Guardrails: disabled through `/tmp/cosmos3_no_guardrails.yaml`

## Help

```bash
scripts/cosmos3_generator_test.sh --help
```

## Common examples

Run text-to-image on GPU 2:

```bash
scripts/cosmos3_generator_test.sh \
  --restart-server \
  --gpu-id 2 \
  --mode t2i \
  --size 832x480 \
  --prompt "A realistic warehouse robot carrying a blue box."
```

Run text-to-video:

```bash
scripts/cosmos3_generator_test.sh \
  --restart-server \
  --gpu-id 2 \
  --mode t2v \
  --size 832x480 \
  --frames 49 \
  --fps 16 \
  --steps 20 \
  --prompt "A warehouse robot drives forward while carrying a blue box."
```

Run image-to-video from an existing image:

```bash
scripts/cosmos3_generator_test.sh \
  --restart-server \
  --gpu-id 2 \
  --mode i2v \
  --input-image ./input.png \
  --size 832x480 \
  --frames 49 \
  --prompt "The robot starts from the provided image and drives forward."
```

Run all modes:

```bash
scripts/cosmos3_generator_test.sh \
  --restart-server \
  --gpu-id 2 \
  --mode all \
  --size 832x480 \
  --frames 49 \
  --steps 20 \
  --prefix run01 \
  --prompt "A realistic warehouse robot carrying a blue box."
```

Reuse an already running service:

```bash
scripts/cosmos3_generator_test.sh \
  --no-start-server \
  --mode t2i \
  --size 832x480 \
  --prefix reuse01 \
  --prompt "A realistic warehouse robot carrying a blue box."
```

Bind container CPU cores:

```bash
scripts/cosmos3_generator_test.sh \
  --restart-server \
  --gpu-id 2 \
  --cpuset-cpus 0-15 \
  --mode t2i \
  --size 832x480 \
  --prompt "A realistic warehouse robot carrying a blue box."
```

`--cpu-id` is an alias for `--cpuset-cpus`.

## Parameters

Common options:

- `--mode MODE`: `t2i`, `t2v`, `i2v`, or `all`.
- `--prompt TEXT`: positive prompt.
- `--negative-prompt TEXT`: negative prompt.
- `--size WIDTHxHEIGHT`: output resolution, for example `832x480`.
- `--steps N`: diffusion inference steps.
- `--seed N`: seed.
- `--output-dir DIR`: output directory.
- `--prefix NAME`: output filename prefix.

Video options:

- `--frames N`: number of video frames.
- `--fps N`: video FPS.
- `--guidance N`: guidance scale.
- `--flow-shift N`: flow shift.
- `--input-image PATH`: input image for `i2v`.

Docker/server options:

- `--gpu-id ID`: GPU device ID passed to Docker.
- `--cpuset-cpus LIST`: Docker CPU set, for example `0-15`.
- `--cpu-id LIST`: alias for `--cpuset-cpus`.
- `--port N`: server port.
- `--container-name NAME`: Docker container name.
- `--cache-dir DIR`: Hugging Face cache path on host.
- `--workspace DIR`: workspace mount path.
- `--image IMAGE`: Docker image.
- `--model MODEL`: Hugging Face model ID.
- `--no-start-server`: call an existing server only.
- `--restart-server`: remove and recreate the service container before testing.
- `--keep-server`: leave service running after tests.

## Output naming

With `--prefix run01 --size 832x480 --frames 49`, outputs look like:

```text
run01_t2i_832x480.json
run01_t2i_832x480.png
run01_t2v_832x480_49f.mp4
run01_i2v_832x480_49f.mp4
```

## Operational notes

- Use `--restart-server --gpu-id <free_gpu>` when switching GPUs or after a CUDA OOM.
- A service on one H100 used about `34-36GB` of GPU memory after startup.
- Higher resolution and longer video generation need more GPU memory.
- If a request returns HTTP 500 and logs show `CUDA error: out of memory`, restart on a freer GPU or lower `--size`, `--frames`, or `--steps`.
- The script passes host HTTP/HTTPS proxy variables into the container and clears `ALL_PROXY`/`all_proxy`, matching the model download setup.
- The script leaves the Docker service running by default.

Check the running service:

```bash
docker ps --filter name=cosmos3-nano-generator
curl -sS http://localhost:8000/v1/models
```

Stop the service:

```bash
docker stop cosmos3-nano-generator
```

Check GPU memory:

```bash
nvidia-smi --query-gpu=index,memory.used,memory.total --format=csv,noheader
```

## Verified run

The script was verified with:

```bash
scripts/cosmos3_generator_test.sh \
  --restart-server \
  --gpu-id 2 \
  --mode t2i \
  --size 320x192 \
  --prefix script_smoke_gpu2 \
  --prompt "A compact warehouse robot carrying a blue box, clean industrial floor."
```

Generated files:

```text
script_smoke_gpu2_t2i_320x192.json
script_smoke_gpu2_t2i_320x192.png
```

