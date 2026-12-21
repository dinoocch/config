{
  config.homeManager.modules.dev =
    {
      config,
      inputs,
      lib,
      pkgs,
      ...
    }:
    with lib;
    let
      cfg = config.dino.dev;
      rustBin = inputs.rust-overlay.lib.mkRustBin { } pkgs;
      rustToolchain = rustBin.stable."1.100.1".default.override {
        extensions = [
          "rust-src"
          "rust-analyzer"
        ];
      };
    in
    {
      options.dino.dev = {
        cpp = mkOption {
          type = types.bool;
          description = "Install cpp build tooling";
          default = true;
        };

        rust = mkOption {
          type = types.bool;
          description = "Install rust tooling";
          default = true;
        };
      };

      config = mkMerge [
        {
          home.packages = with pkgs; [
            zig
            zls
          ];
        }

        (mkIf cfg.cpp {
          home.packages = with pkgs; [
            gnumake
            gcc
          ];
        })

        (mkIf cfg.rust {
          home.packages = with pkgs; [
            iconv
            rustToolchain
            cargo-generate
            cargo-flamegraph
            cargo-nextest
            cargo-watch
          ];

          home.sessionVariables = {
            RUST_SRC_PATH = "${rustToolchain}/lib/rustlib/src/rust/library";
            RUST_BACKTRACE = 1;
          };
        })

        {
          programs.direnv.enable = true;
          programs.k9s.enable = true;
        }

        {
          # LSPs/formatters for neovim (modules/home/neovim) that only make
          # sense when this dev module is imported.
          home.packages = with pkgs; [
            tree-sitter
            lua-language-server
            stylua
            shfmt
            pyright
            taplo
            nixpkgs-fmt
            nil
            fzf
          ];
        }
      ];
    };
}
