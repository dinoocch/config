{
  config.nixos.modules.llama-cpp =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      options.dino.localLlm.contextSize = lib.mkOption {
        type = lib.types.ints.positive;
        default = 32768;
        description = "Context tokens available to llama-server and its local agent clients.";
      };

      config = {
        services.llama-cpp = {
          enable = true;
          package = pkgs.llama-cpp.override { cudaSupport = true; };

          # Keep inference private; a future agent/frontend can proxy LAN access.
          host = "127.0.0.1";
          port = 8081;
          openFirewall = false;

          # Download on first start into the service's persistent LLAMA_CACHE
          # (/var/cache/llama-cpp), rather than putting model weights in /nix/store.
          extraFlags = [
            "--hf-repo"
            "unsloth/Qwen3.8-27B-GGUF"
            "--hf-file"
            "Qwen3.8-27B-UD-Q4_K_M.gguf"
            "--alias"
            "qwen3.8-27b"
            # Start with text inference only; skip the optional vision projector.
            "--no-mmproj"
            "--n-gpu-layers"
            "99"
            "--ctx-size"
            (toString config.dino.localLlm.contextSize)
            "--parallel"
            "1"
            "--jinja"
            # Qwen3.8's recommended sampling defaults for thinking mode.
            "--temp"
            "1.0"
            "--top-p"
            "0.95"
            "--top-k"
            "20"
            "--min-p"
            "0.0"
            "--repeat-penalty"
            "1.0"
          ];
        };

        # First startup needs network access to fetch the model.
        systemd.services.llama-cpp = {
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
        };
      };
    };
}
