{
  lib,
  config,
  pkgs,
  ...
}:
{
  imports = [ ../tailnet-vhosts ];

  options.machine.meta = lib.mkOption {
    description = "Machine metadata";

    type = lib.types.submodule {
      # We allow for freeform options.
      # https://nixos.org/manual/nixos/stable/#sec-freeform-modules
      freeformType = with lib.types; attrsOf str;

      options.ipTailscale = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
      };
    };
  };

  config = {
    security.pki.certificates = [
      # step-ca root CA. From: http://ca.mesh.gq/roots.pem
      (builtins.readFile ../step-ca/roots.pem)
    ];

    # PQ key that agenix decrypts with on each platform
    age.identityPaths = [ "/etc/age/host-pq.key" ];

    # Enable firewall
    networking.firewall.enable = true;

    # Blocked distracting websites.
    networking.hosts =
      let
        blocked = [
          "x.com"
          "instagram.com"
          "www.instagram.com"
        ];
      in
      {
        "0.0.0.0" = blocked;
        "::" = blocked;
      };

    # Use latest kernel version.
    boot.kernelPackages = lib.mkDefault pkgs.linuxPackages_latest;

    # Enable tmux.
    programs.tmux = {
      enable = true;
      clock24 = true;
    };

    # Enable both flakes and nix-command
    nix.settings = {
      experimental-features = [
        "nix-command"
        "flakes"
      ];
      substituters = [
        "https://cache.nixos-cuda.org"
        "https://cache.numtide.com"
      ];
      trusted-public-keys = [
        "cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
        "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      ];
    };

    # Automatic garbe collection
    nix.gc = {
      automatic = true;
      dates = "weekly";
      options = "--delete-older-than 30d";
    };

    # Allow unfree packages
    nixpkgs.config.allowUnfree = true;

    # Show which package provide this command. Per [1:  you need to make sure that
    # root’s channels include a channel named nixos:

    # nix-channel --add https://nixos.org/channels/nixos-unstable nixos
    # sudo nix-channel --update
    # - [1] https://discourse.nixos.org/t/command-not-found-unable-to-open-database/3807
    programs.command-not-found.enable = true;

    # https://wiki.nixos.org/wiki/Fonts#Configuring_fonts
    fonts = {
      enableDefaultPackages = true;
      packages = with pkgs; [
        hack-font
        noto-fonts
        noto-fonts-cjk-sans
        noto-fonts-color-emoji
      ];

      fontconfig = {
        defaultFonts = {
          serif = [
            "Noto Serif"
            "Noto Color Emoji"
          ];
          sansSerif = [
            "Noto Sans"
            "Noto Color Emoji"
          ];
          monospace = [
            "hack-font"
            "Noto Color Emoji"
          ];
        };
      };
    };
    # Packages to be installed system-wide.
    environment.systemPackages = with pkgs; [
      broot
      btop
      colmena
      dig
      git
      git-lfs
      jq
      lazygit
      lsof
      nano
      npins
      ripgrep
      wget
      whois
    ];

    # Memory management service, more aggressive than default oom agent.
    # If avail memory <= 5%, start killing bigger processes.
    services.earlyoom = {
      enable = true;
      freeMemThreshold = 5;
    };
  };

}
