{
  config.nixos.modules.moltis =
    {
      config,
      inputs,
      pkgs,
      ...
    }:
    let
      hostname = "agent.dinoocch.dev";
      moltis = pkgs.callPackage ../_lib/moltis-package.nix { };
      stateDir = "/var/lib/moltis";
      toolRoot = pkgs.buildEnv {
        name = "moltis-sandbox-tools";
        paths = with pkgs; [
          bashInteractive
          coreutils
          findutils
          gnugrep
          gnused
          gawk
          git
          python3
          jq
          cacert
          dockerTools.fakeNss
        ];
        pathsToLink = [
          "/bin"
          "/etc"
        ];
      };
      imageTag = "nix-${builtins.substring 0 12 (builtins.hashString "sha256" (toString toolRoot))}";
      imageName = "moltis-rome-sandbox";
      imageRef = "${imageName}:${imageTag}";
      toolImage = pkgs.dockerTools.buildLayeredImage {
        name = imageName;
        tag = imageTag;
        contents = [ toolRoot ];
        extraCommands = ''
          mkdir -p home/sandbox tmp
          chmod 1777 tmp
        '';
        config = {
          Cmd = [ "/bin/bash" ];
          WorkingDir = "/home/sandbox";
          Env = [
            "PATH=/bin"
            "HOME=/home/sandbox"
            "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
          ];
        };
      };
      settings = (pkgs.formats.toml { }).generate "moltis.toml" {
        server = {
          bind = "127.0.0.1";
          port = 13131;
          external_url = "https://${hostname}";
          open_browser = "never";
          terminal_enabled = false;
        };
        identity.name = "Rome";
        auth.disabled = false;
        # nginx terminates HTTPS; the backend is accessible only on loopback.
        tls.enabled = false;
        providers = {
          offered = [ "custom-rome" ];
          custom-rome = {
            enabled = true;
            # Not a credential: llama-server is private and has no API key.
            api_key = "local";
            base_url = "http://127.0.0.1:8081/v1";
            models = [ "qwen3.8-27b" ];
            # Budget against the server's configured window, not the model's
            # published maximum (which is much larger).
            model_overrides."qwen3.8-27b".context_window = config.dino.localLlm.contextSize;
          };
          local-llm.enabled = false;
        };
        chat = {
          priority_models = [ "custom-rome::qwen3.8-27b" ];
          compaction.threshold_percent = 0.7;
        };
        channels.offered = [ ];
        # The bundled catalog is large and unrelated to this scratch assistant.
        # Disabling it removes skill metadata/guidance from every chat prompt.
        skills = {
          enabled = false;
          enable_self_improvement = false;
          auto_load = [ ];
        };
        tools = {
          # Start with scratch-workspace tools only, not server-side web/MCP tools.
          policy.allow = [
            "exec"
            "Read"
            "Write"
            "Edit"
            "MultiEdit"
            "Glob"
            "Grep"
          ];
          agent_max_iterations = 10;
          agent_timeout_secs = 300;
          # Browser automation is separate from the chat UI. Do not pre-pull a
          # Chromium image while this initial setup has public egress disabled.
          browser.enabled = false;
          exec = {
            host = "local";
            sandbox = {
              backend = "podman";
              mode = "all";
              scope = "session";
              image = imageRef;
              # All tools come from Nix; no apt provisioning or remote image pulls.
              packages = [ ];
              workspace_mount = "none";
              managed_files_mount = "none";
              home_persistence = "session";
              network = "blocked";
              no_network = true;
              allow_host_podman = false;
              allow_nested_podman = false;
              resource_limits = {
                memory_limit = "1G";
                cpu_quota = 2.0;
                pids_max = 128;
              };
            };
          };
        };
      };
      containersConf = (pkgs.formats.toml { }).generate "moltis-containers.conf" {
        engine.cgroup_manager = "cgroupfs";
        # Enforce this independently of Moltis's identity-based image detection.
        containers.read_only = true;
      };
      storageConf = (pkgs.formats.toml { }).generate "moltis-storage.conf" {
        storage = {
          driver = "overlay";
          graphroot = "${stateDir}/containers/storage";
          rootless_storage_path = "${stateDir}/containers/storage";
          runroot = "/run/moltis/containers";
          # rome stores /var/lib on ZFS; use FUSE rather than native overlayfs.
          options.overlay.mount_program = "${pkgs.fuse-overlayfs}/bin/fuse-overlayfs";
        };
      };
    in
    {
      imports = [ inputs.agenix.nixosModules.default ];

      age.secrets.cloudflare-api-token = {
        file = ../../secrets/cloudflare-api-token.age;
        mode = "0400";
      };
      security.acme.certs.${hostname} = {
        dnsProvider = "cloudflare";
        # The LAN intercepts port-53 DNS, including queries to authoritative
        # servers. Wait for Cloudflare instead of using that local precheck;
        # Let's Encrypt still verifies the public TXT record independently.
        extraLegoFlags = [ "--dns.propagation-wait=60s" ];
        credentialFiles.CF_DNS_API_TOKEN_FILE = config.age.secrets.cloudflare-api-token.path;
        group = "nginx";
        reloadServices = [ "nginx" ];
      };
      services.nginx = {
        enable = true;
        recommendedTlsSettings = true;
        recommendedOptimisation = true;
        virtualHosts.${hostname} = {
          forceSSL = true;
          useACMEHost = hostname;
          listenAddresses = [ "0.0.0.0" ];
          extraConfig = ''
            # LAN IPv4 / loopback only, even if a router port is later forwarded.
            allow 127.0.0.0/8;
            allow 10.0.0.0/8;
            allow 172.16.0.0/12;
            allow 192.168.0.0/16;
            deny all;
            client_max_body_size 32m;
            add_header Strict-Transport-Security "max-age=31536000" always;
          '';
          locations."/" = {
            proxyPass = "http://127.0.0.1:13131";
            proxyWebsockets = true;
            recommendedProxySettings = false;
            extraConfig = ''
              proxy_set_header Host $host;
              proxy_set_header X-Real-IP $remote_addr;
              proxy_set_header X-Forwarded-For $remote_addr;
              proxy_set_header X-Forwarded-Proto $scheme;
              proxy_set_header X-Forwarded-Host $host;
              proxy_set_header Forwarded "";
              proxy_set_header CF-Connecting-IP "";
              proxy_buffering off;
              proxy_read_timeout 600s;
              proxy_send_timeout 600s;
            '';
          };
        };
      };

      boot.kernelModules = [ "fuse" ];
      virtualisation.podman.enable = true;
      # The service invokes rootless Podman directly, not the rootful API daemon.
      systemd.sockets.podman.enable = false;
      users.groups.moltis = { };
      users.users.moltis = {
        isSystemUser = true;
        group = "moltis";
        home = stateDir;
        createHome = true;
        homeMode = "0700";
        autoSubUidGidRange = true;
      };

      environment.systemPackages = [ moltis ];
      system.build = {
        inherit moltis;
        moltisConfig = settings;
        moltisSandboxImage = toolImage;
      };

      systemd.services.moltis = {
        description = "Moltis local AI assistant";
        wantedBy = [ "multi-user.target" ];
        wants = [
          "network-online.target"
          "llama-cpp.service"
        ];
        after = [
          "network-online.target"
          "llama-cpp.service"
        ];
        path = with pkgs; [
          config.virtualisation.podman.package
          coreutils
          openssl
        ];
        environment = {
          HOME = stateDir;
          XDG_DATA_HOME = "${stateDir}/.local/share";
          XDG_CONFIG_HOME = "${stateDir}/.config";
          XDG_RUNTIME_DIR = "/run/moltis";
          CONTAINERS_CONF = toString containersConf;
          CONTAINERS_STORAGE_CONF = toString storageConf;
          MOLTIS_TERMINAL_DISABLED = "true";
          # Trust nginx's sanitized forwarding headers, not loopback as proof
          # that a browser is local. Keep API/password auth on proxied requests.
          MOLTIS_BEHIND_PROXY = "true";
          MOLTIS_EXTERNAL_URL = "https://${hostname}";
          MOLTIS_CONFIG_DIR = "${stateDir}/config";
          MOLTIS_DATA_DIR = "${stateDir}/data";
          # Prevent accidental auth/sandbox disablement through config-file edits.
          MOLTIS_AUTH__DISABLED = "false";
          MOLTIS_SKILLS__ENABLED = "false";
          MOLTIS_SKILLS__ENABLE_SELF_IMPROVEMENT = "false";
          MOLTIS_TOOLS__EXEC__SANDBOX__BACKEND = "podman";
          MOLTIS_TOOLS__EXEC__SANDBOX__MODE = "all";
          MOLTIS_TOOLS__EXEC__SANDBOX__NETWORK = "blocked";
          MOLTIS_TOOLS__EXEC__SANDBOX__ALLOW_HOST_PODMAN = "false";
          MOLTIS_TOOLS__EXEC__SANDBOX__ALLOW_NESTED_PODMAN = "false";
        };
        preStart = ''
          umask 077
          mkdir -p "$MOLTIS_CONFIG_DIR" "$MOLTIS_DATA_DIR"
          # Core settings are Nix-managed; UI file-config edits reset on restart.
          install -m600 ${settings} "$MOLTIS_CONFIG_DIR/moltis.toml"
          if [ ! -s "${stateDir}/initial-password" ]; then
            openssl rand -base64 32 > "${stateDir}/initial-password"
          fi
          # Fail startup if rootless Podman cannot initialize. Never fall back
          # to unrestricted host execution because a container engine is absent.
          podman info > /dev/null
          if ! podman image exists ${imageRef}; then
            podman load --input ${toolImage}
          fi
        '';
        script = ''
          export MOLTIS_PASSWORD="$(< ${stateDir}/initial-password)"
          exec ${moltis}/bin/moltis --no-open-browser gateway
        '';
        serviceConfig = {
          User = "moltis";
          Group = "moltis";
          StateDirectory = "moltis";
          StateDirectoryMode = "0700";
          RuntimeDirectory = "moltis";
          RuntimeDirectoryMode = "0700";
          WorkingDirectory = stateDir;
          Restart = "on-failure";
          RestartSec = 10;
          UMask = "0077";
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          # Allow the LAN UI and local model server, not public internet egress.
          IPAddressDeny = "any";
          IPAddressAllow = [
            "localhost"
            "10.0.0.0/8"
            "172.16.0.0/12"
            "192.168.0.0/16"
            "fc00::/7"
            "fe80::/10"
          ];
          # newuidmap/newgidmap need setuid for rootless Podman. Do not add
          # NoNewPrivileges or namespace restrictions to this controller unit.
          NoNewPrivileges = false;
          Delegate = true;
          MemoryMax = "4G";
          TasksMax = 512;
        };
      };

      # LAN-only nginx ingress. Neither model API nor Moltis backend is exposed.
      networking.firewall.interfaces.enp6s0f1np1.allowedTCPPorts = [
        80 # Redirect to HTTPS; certificate validation uses DNS-01, not HTTP.
        443
      ];
    };
}
