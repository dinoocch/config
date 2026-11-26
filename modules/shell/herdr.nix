{
  config.nixos.modules.herdr-core =
    { username, ... }:
    {
      # Keep the user's systemd instance (and herdr-core's transient hc-serve
      # unit) alive at boot and after SSH logout.
      users.users."${username}".linger = true;
    };

  config.homeManager.modules.herdr =
    {
      inputs,
      lib,
      pkgs-unstable,
      ...
    }:
    let
      inherit (inputs.llm-agents.packages.${pkgs-unstable.stdenv.hostPlatform.system}) herdr-core;
    in
    {
      home.packages = [
        pkgs-unstable.herdr
        herdr-core
      ];

      # herdr-core (hc) runs its daemon as a transient systemd user unit
      # (hc-serve-*). This oneshot triggers `hc server start` at boot (via
      # linger) so remote `hc machine add` / SSH peers find a running core
      # without waiting for an interactive login.
      systemd.user.services.herdr-core = {
        Unit = {
          Description = "Start the herdr-core (hc) server at boot";
          Documentation = "https://herdr.dev/core/";
        };
        Service = {
          Type = "oneshot";
          RemainAfterExit = true;
          WorkingDirectory = "%h";
          ExecStart = "${lib.getExe herdr-core} server start";
        };
        Install.WantedBy = [ "default.target" ];
      };
    };
}
