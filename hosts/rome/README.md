# Local inference on rome

`rome` imports `modules/services/llama-cpp.nix`, which runs the NixOS
`llama-cpp` service with CUDA enabled for the RTX 3090.

## Initial configuration

- Model: `unsloth/Qwen3.8-27B-GGUF`, `Qwen3.8-27B-UD-Q4_K_M.gguf`
  (16.5 GB of weights, about 15.3 GiB; runtime memory is additional).
- API model name: `qwen3.8-27b`.
- Context: 8192 tokens, one inference slot, all model layers requested on GPU.
- Text inference only initially (`--no-mmproj` skips the vision projector).
- Thinking-mode sampling defaults: temperature 1.0, top-p 0.95, top-k 20,
  min-p 0.0, repetition penalty 1.0.
- Endpoint: `http://127.0.0.1:8081`, with an OpenAI-compatible API under `/v1`.
- Jinja chat templates enabled for model-specific formatting/tool support.
- No firewall port opened. This is not an authenticated LAN service.

The model is fetched from Hugging Face on the first service start and cached in
`/var/cache/llama-cpp` (managed by systemd's `CacheDirectory`). Weights are not
part of the Nix store or system closure. The repository/filename is configured,
but the remote model revision is not pinned; this is a convenient initial setup,
not a fully reproducible model artifact. The first startup needs internet access
and enough disk space for the weights, and the endpoint is unavailable until
loading finishes. This GGUF declares the `qwen35` architecture, which is supported
by our pinned llama.cpp build; actual GPU fit and template/tool behavior still
need a runtime smoke test on `rome`.

## Deploy

Include the new module in Git before using a Git-backed flake (otherwise Nix
won't see it). From this checkout on `rome`:

```sh
sudo nixos-rebuild switch --flake .#rome
```

The CUDA-enabled package may require a substantial first build if no binary
cache has it. Deployment also starts the service and its initial model download.

## Verify

On `rome`:

```sh
nvidia-smi
systemctl status llama-cpp
sudo journalctl -u llama-cpp -f
```

Look for CUDA device detection and model layers offloaded to GPU in the logs.
After loading completes:

```sh
curl --fail http://127.0.0.1:8081/health
curl --fail http://127.0.0.1:8081/v1/models
curl --fail http://127.0.0.1:8081/v1/chat/completions \
  -H 'Content-Type: application/json' \
  -d '{"model":"qwen3.8-27b","messages":[{"role":"user","content":"Say hello in one sentence."}],"chat_template_kwargs":{"enable_thinking":false},"temperature":0.7,"top_p":0.8,"presence_penalty":1.5,"max_tokens":128}'
```

Qwen3.8 thinks by default, which can consume many output tokens. This smoke test
uses `chat_template_kwargs.enable_thinking=false` and the model's recommended
non-thinking sampling settings. Omit those overrides to use the configured
thinking-mode defaults.

## Browser access from another machine

The bundled llama-server chat UI can be used through an SSH tunnel:

```sh
ssh -N -L 8081:127.0.0.1:8081 rome
```

Then open `http://localhost:8081`. Keep the inference API on localhost when adding
an agent or authenticated LAN frontend later.

## Tuning

Edit `modules/services/llama-cpp.nix` to change the model, context size, or server
flags. If VRAM runs out, first reduce context size or use a smaller model; partial
CPU offload is possible by lowering `--n-gpu-layers`, but will usually be slower.
The service uses the upstream NixOS module's unprivileged dynamic user and
hardening defaults. It automatically retries failed starts after five minutes.
