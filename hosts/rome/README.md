# Local inference on rome

The local inference stack is currently **disabled**: the `llama-cpp` and
`moltis` module imports are commented out in `hosts/rome/default.nix`.
Apply with `sudo nixos-rebuild switch --flake .#rome` on rome to stop the
services and remove the Moltis HTTPS site from the active configuration.
Existing model caches and Moltis state are not deleted.

To re-enable the setup, uncomment both imports and rebuild. The instructions
below describe the enabled setup. `modules/services/llama-cpp.nix` runs the
NixOS `llama-cpp` service with CUDA enabled for the RTX 3090.

## Initial configuration

- Model: `unsloth/Qwen3.8-27B-GGUF`, `Qwen3.8-27B-UD-Q4_K_M.gguf`
  (16.5 GB of weights, about 15.3 GiB; runtime memory is additional).
- API model name: `qwen3.8-27b`.
- Context: 32768 tokens, one inference slot, all model layers requested on GPU.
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

Set `dino.localLlm.contextSize` in rome's host configuration to change the context
size (default: 32768). This sets both llama-server's capacity and Moltis's model
context override; do not budget against the model's published maximum. Moltis
starts automatic compaction at 70% to leave headroom for generated replies.
Edit `modules/services/llama-cpp.nix` for other model/server flags.
If VRAM runs out, first reduce context size or use a smaller model; partial
CPU offload is possible by lowering `--n-gpu-layers`, but will usually be slower.
The service uses the upstream NixOS module's unprivileged dynamic user and
hardening defaults. It automatically retries failed starts after five minutes.

## Moltis web assistant

`modules/services/moltis.nix` adds Moltis with an authenticated HTTPS UI:

- URL: **`https://agent.dinoocch.dev`** on standard HTTPS port 443.
- Add a local DNS A record for `agent.dinoocch.dev` pointing to rome's LAN IPv4
  (`192.168.1.231` at setup time). No public A/AAAA record or router forwarding
  is required for certificate issuance.
- nginx terminates HTTPS using Let's Encrypt and proxies HTTP to Moltis at
  `127.0.0.1:13131`, including WebSockets and unbuffered streaming.
- Moltis's external URL and proxy mode are configured for this hostname so
  secure cookies, authentication, and passkeys use the right origin. nginx
  overwrites forwarding headers instead of accepting client-supplied IPs.
- Provider: `custom-rome`, pointing to `http://127.0.0.1:8081/v1`.
- Model: `custom-rome::qwen3.8-27b` in Moltis; `qwen3.8-27b` at llama-server.
- Context budget matches `dino.localLlm.contextSize` (32K by default), with
  automatic compaction starting at 70% of the budget.
- Only ports 80 (HTTPS redirect) and 443 are opened on `enp6s0f1np1`.
  nginx listens on IPv4 and restricts the HTTPS site to private IPv4/loopback
  clients. The previous 13131/13132 LAN listeners are no longer exposed.
- The built-in unsandboxed host terminal is disabled.

Moltis is packaged from the hash-pinned upstream `20261023.01` Linux release,
including its web/WASM assets (`modules/_lib/moltis-package.nix`). This is a
prebuilt binary, not a minimal source build; the enabled agent tools are limited
by configuration to execution and file tools. Skills and skill self-improvement
are disabled: the bundled catalog otherwise adds substantial prompt context
on every turn. This does not delete existing skill files. Start a new chat after
applying the change if the old conversation contains loaded skill content.

### Deploy and log in

Track the new Nix files in Git before deploying with `nixos-rebuild`:

```sh
sudo nixos-rebuild switch --flake .#rome
systemctl status moltis nginx
sudo journalctl -u acme-order-renew-agent.dinoocch.dev -u nginx -u moltis -f
```

First startup initializes rootless Podman and imports the Nix-built tool image.
It fails rather than starting without a working container engine. The separate
model server may still be downloading/loading; the UI can start before inference
is ready.

An initial random password is generated locally, outside the Nix store:

```sh
sudo head -n1 /var/lib/moltis/initial-password
```

Use it to log in, then change the password through the UI if desired. Moltis
imports this password only when its credential store has no password yet; a
later UI password change is not reset by service restarts.

### Certificate issuance and renewal

The NixOS ACME service uses Cloudflare DNS-01: it temporarily creates the
`_acme-challenge.agent.dinoocch.dev` TXT record in the **public** `dinoocch.dev`
zone. A local DNS override for the UI does not replace that validation step.
The Cloudflare token needs Zone DNS Edit / Zone Read access for this zone.

The existing `secrets/cloudflare-api-token.age` is encrypted for dino, venice,
and rome's Ed25519 host key. agenix decrypts it root-only; the ACME service loads
it as a systemd credential. Moltis receives neither this token nor the TLS key.
The ACME job is separate from Moltis's network-restricted service, so issuance
and renewal can reach Cloudflare and Let's Encrypt. Renewals reload nginx.

Port-53 DNS queries from rome are intercepted by the LAN resolver, including
queries explicitly addressed to public/authoritative servers. lego therefore
uses `--dns.propagation-wait=60s` rather than trusting a local propagation check.
This skips only the client-side precheck: Let's Encrypt still checks the public
TXT record itself. Changing `dnsResolver` to `1.1.1.1:53` alone does not bypass
the LAN interception.

Wait for successful issuance before logging in. If the browser shows a
certificate warning, inspect the ACME journal instead of trusting the temporary
bootstrap certificate. A successful certificate is publicly trusted; there is
no Moltis local CA to install for this hostname.

```sh
# This unit performs real certificate issuance/renewal.
systemctl status acme-order-renew-agent.dinoocch.dev
sudo systemctl start acme-order-renew-agent.dinoocch.dev
sudo journalctl -u acme-order-renew-agent.dinoocch.dev --no-pager -n 80
curl --resolve agent.dinoocch.dev:443:192.168.1.231 \
  https://agent.dinoocch.dev/health
```

`acme-agent.dinoocch.dev` only ensures a fallback certificate exists. An
`active (exited)` status on that unit does **not** mean Let's Encrypt succeeded.
An issuer named `minica root ca …` is the temporary bootstrap certificate.

Changing the public hostname changes the WebAuthn origin. Existing passkeys
registered against the old hostname/IP may need to be registered again; the
stored password remains valid.

### Containment and state

- Dedicated `moltis` user, private home under `/var/lib/moltis`; no Docker/Podman
  host socket access is granted to agent containers.
- Explicit rootless Podman backend; service startup checks it with `podman info`.
- The tool image is built by Nix, with shell/coreutils, Git, Python, and jq. There
  are no remote image pulls or apt provisioning steps. The image tag changes
  with the tool closure. Podman's per-service config enforces a read-only root
  filesystem independently of Moltis's prebuilt-image detection.
- Each session has a persistent scratch home inside its container. Neither the
  host workspace nor managed Files are mounted into it initially.
- Tool containers have no network, no GPU passthrough, dropped capabilities,
  and no-new-privileges. Limits: 1 GiB memory, 2 CPUs, 128 processes per container.
- The controller service has a 4 GiB memory limit and 512-task limit, filesystem
  protection, and systemd IP filtering allowing loopback and private/link-local
  networks only. Public internet tools/integrations will not work in this setup.
  IP filtering requires kernel cgroup-BPF support; check the journal for warnings
  on deployment. It does not isolate the controller from other LAN services.
- The controller needs `NoNewPrivileges=false` and cgroup delegation for
  rootless Podman's UID/GID mapping helpers. Agent containers still enable
  no-new-privileges. The rootful Podman socket is disabled.
- Podman uses FUSE overlay storage for rome's ZFS-backed `/var/lib`.

Config is copied from Nix to `/var/lib/moltis/config/moltis.toml` on every service
start. Config-file changes through the UI will be overwritten on restart; edit
`modules/services/moltis.nix` for durable core changes. Chats, authentication,
and sandbox homes persist under `/var/lib/moltis`; back up that directory as
sensitive data.

Start with a simple chat, then ask it to create and read a test file under
`/home/sandbox`. Confirm the selected backend is **Podman**, and do not disable
session sandboxing or enable host-terminal/socket passthrough. Container-image
and nginx-proxied web/auth smoke tests have passed locally. Let's Encrypt
issuance and end-to-end Qwen inference still need verification after deployment.
