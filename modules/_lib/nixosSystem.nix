{
  nixpkgs,
  home-manager,
  system,
  specialArgs,
  nixos-modules,
  home-module,
}:
let
  inherit (specialArgs) username;
  pkgs = import nixpkgs {
    inherit system;
    config.allowUnfree = true;
  };
in
nixpkgs.lib.nixosSystem {
  inherit specialArgs;
  modules = nixos-modules ++ [
    { nixpkgs.pkgs = pkgs; }
    {
      # make `nix run nixpkgs#nixpkgs` use the same nixpkgs as the one used by this flake.
      nix.registry.nixpkgs.flake = nixpkgs;

      # make `nix repl '<nixpkgs>'` use the same nixpkgs as the one used by this flake.
      environment.etc."nix/inputs/nixpkgs".source = "${nixpkgs}";
      nix.nixPath = [ "/etc/nix/inputs" ];
    }

    home-manager.nixosModules.home-manager
    {
      home-manager = {
        useGlobalPkgs = true;
        useUserPackages = true;
        extraSpecialArgs = specialArgs;
        users."${username}" = home-module;
      };
    }
  ];
}
