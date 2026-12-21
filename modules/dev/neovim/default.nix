{
  config.homeManager.modules.base = {
    home = {
      file.".config/nvim" = {
        source = ./config;
      };
    };

    programs = {
      neovim = {
        enable = true;
        defaultEditor = true;
        viAlias = false;
        vimAlias = true;
        withPython3 = false;
        withNodeJs = false;
        withRuby = false;
      };
    };
  };
}
