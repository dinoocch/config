{ config, ... }:
{
  config = {
    nixos.modules.rome =
      {
        config,
        pkgs,
        username,
        ...
      }:
      {
        imports = [ ./_hardware-configuration.nix ];

        environment.systemPackages = [ pkgs.colmena ];

        boot = {
          supportedFilesystems = [
            "ext4"
            "btrfs"
            "xfs"
            # "zfs"
            "ntfs"
            "fat"
            "vfat"
            "exfat"
            "cifs"
          ];

          initrd = {
            availableKernelModules = [
              "mlx5_core"
              "tpm_crb"
              "tpm_tis"
            ];

            # Copy the TPM2-sealed ZFS passphrase into the initrd (never into
            # /nix/store). Create it once on rome with:
            #   sudo mkdir -p /etc/zfs
            #   sudo systemd-creds encrypt --with-key=tpm2 --tpm2-pcrs="" \
            #     --name=zfs-rpool-nixos - /etc/zfs/rpool-nixos.cred
            #   sudo chmod 0600 /etc/zfs/rpool-nixos.cred
            # Note: --tpm2-pcrs="" binds only to rome's physical TPM (protects
            # against disk removal, not physical access to the whole machine;
            # full boot-state binding requires Secure Boot + signed UKIs).
            # systemd-boot appends initrd secrets to the initrd on /boot at
            # switch time, so /etc/zfs/rpool-nixos.cred must exist before
            # running `nixos-rebuild switch`.
            secrets."/etc/zfs/rpool-nixos.cred" = "/etc/zfs/rpool-nixos.cred";

            systemd = {
              enable = true;
              tpm2.enable = true;

              extraBin = {
                systemd-creds = "${config.boot.initrd.systemd.package}/bin/systemd-creds";
              };

              # Wait for the TPM2 device and initrd secrets before importing
              # rpool, then attempt to unseal the passphrase via TPM2. If
              # unsealing fails (or the credential is missing), the normal
              # systemd-ask-password prompt in zfs-import-rpool runs as a
              # fallback (answerable on console or over initrd SSH).
              services.zfs-import-rpool = {
                wants = [ "tpm2.target" ];
                after = [
                  "tpm2.target"
                  "initrd-nixos-copy-secrets.service"
                ];
                preStart = ''
                  if [ -s /etc/zfs/rpool-nixos.cred ]; then
                    if ! zpool list rpool >/dev/null 2>&1; then
                      for _ in $(seq 1 30); do
                        zpool import -d /dev/disk/by-id -N rpool >/dev/null 2>&1 && break
                        sleep 1
                      done
                    fi
                    if zpool list rpool >/dev/null 2>&1; then
                      ks="$(zfs get -H -o value keystatus rpool/nixos 2>/dev/null || true)"
                      if [ "$ks" = "unavailable" ]; then
                        systemd-creds decrypt --name=zfs-rpool-nixos /etc/zfs/rpool-nixos.cred - \
                          | zfs load-key rpool/nixos \
                          || echo "TPM2 unlock of rpool/nixos failed; falling back to password prompt" >&2
                      fi
                    fi
                  fi
                '';
              };

              # Fallback remote unlock over SSH in initrd (port 2222).
              # Connect with: ssh -p 2222 root@rome
              # Then run:     systemd-tty-ask-password-agent
              network = {
                enable = true;
                networks."10-lan" = {
                  matchConfig.Name = "enp*";
                  networkConfig = {
                    DHCP = "yes";
                    IPv6AcceptRA = true;
                  };
                  linkConfig.RequiredForOnline = "no";
                };
              };
            };

            network = {
              enable = true;
              ssh = {
                enable = true;
                port = 2222;
                # Use a dedicated initrd-only host key so the main host SSH
                # private key is not copied into the unencrypted initrd on
                # /boot. Create it once on rome with:
                #   sudo ssh-keygen -t ed25519 -N "" -f /etc/ssh/initrd_ssh_host_ed25519_key
                hostKeys = [ "/etc/ssh/initrd_ssh_host_ed25519_key" ];
                authorizedKeys = config.users.users."${username}".openssh.authorizedKeys.keys;
              };
            };
          };
        };

        networking = {
          hostName = "rome";
          hostId = "2c1a46a1";
          wireless.enable = false;
          networkmanager.enable = false;

          enableIPv6 = true;
          interfaces.enp7s0 = {
            useDHCP = true;
          };
          # defaultGateway = "192.168.5.201";
        };

        system.stateVersion = "23.05";
      };

    nixos.hosts.rome = {
      nixosModules = [
        config.nixos.modules.base
        config.nixos.modules.zfs
        # config.nixos.modules.desktop
        config.nixos.modules.nvidia
        # Local inference stack disabled; re-enable both modules together.
        # config.nixos.modules.llama-cpp
        # config.nixos.modules.moltis
        config.nixos.modules.acme
        config.nixos.modules.herdr-core
        # config.nixos.modules.wayland
        config.nixos.modules.rome
      ];
      homeModule = {
        imports = [
          config.homeManager.modules.base
          config.homeManager.modules.dev
          config.homeManager.modules.git
          config.homeManager.modules.tmux
          config.homeManager.modules.herdr
          config.homeManager.modules.llm
          # config.homeManager.modules.desktop
          # config.homeManager.modules.hyprland
          # config.homeManager.modules.waybar
          # config.homeManager.modules.wayland
          # config.homeManager.modules.wlogout
          # config.homeManager.modules.terminal
          # config.homeManager.modules.gtk
          config.homeManager.modules.rome
        ];
      };
    };
  };
}
