# Edit this configuration file to define what should be installed on
# your system.  Help is available in the configuration.nix(5) man page
# and in the NixOS manual (accessible by running ‘nixos-help’).

{ config, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ../../modules/common
    ../../modules/firefox
    ../../modules/fish
    ../../modules/fonts
    ../../modules/tailscale
    ../../modules/home-manager
    ../../modules/wazuh-agent
    ../../modules/languagetool
    "${(import ../../npins).agenix}/modules/age.nix"
  ];

  # ---------------- Automatically generated  ----------------

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  # The IPU6 camera drivers do not build on kernel 7.4 yet.
  boot.kernelPackages = pkgs.linuxPackages_7_3;
  time.timeZone = "Europe/Paris";
  i18n.defaultLocale = "en_GB.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "fr_FR.UTF-8";
    LC_IDENTIFICATION = "fr_FR.UTF-8";
    LC_MEASUREMENT = "fr_FR.UTF-8";
    LC_MONETARY = "fr_FR.UTF-8";
    LC_NAME = "fr_FR.UTF-8";
    LC_NUMERIC = "fr_FR.UTF-8";
    LC_PAPER = "fr_FR.UTF-8";
    LC_TELEPHONE = "fr_FR.UTF-8";
    LC_TIME = "fr_FR.UTF-8";
  };

  services.xserver = {
    enable = true;
    xkb = {
      layout = "fr";
      variant = "azerty";
    };
  };

  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;

  console.keyMap = "fr";
  services.printing.enable = true;
  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  # The ACPI tables set the CS35L41 speaker amps to internal boost. The hardware
  # uses external boost. With internal boost, the amps stop at medium volume
  # ("Amp short error" in the kernel log), and sound comes from some speakers only.
  # This module adds a quirk entry for SSID 103C8981 that sets external boost.
  boot.extraModulePackages = [
    (config.boot.kernelPackages.callPackage ../../packages/cs35l41-hda-quirk { })
  ];

  # ---------------- My config  ----------------
  machine.meta = {
    ipTailscale = "100.64.0.4";
  };
  # Allows to build for aarch64.
  # https://colmena.cli.rs/unstable/examples/multi-arch.html
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];

  deployment = {
    allowLocalDeployment = true;
    targetHost = null; # Disable colmena SSH deployment.
  };

  virtualisation.docker.enable = true;

  # ---------------- Networking  ----------------

  networking = {
    hostName = "scylla";
    networkmanager = {
      enable = true;
      plugins = [
        pkgs.networkmanager-openvpn
      ];
    };
    nameservers = [
      "80.67.169.12"
      "1.1.1.1"
      "9.9.9.9"

      "80.67.169.40"
      "1.0.0.1"
      "149.112.112.112"
    ];
  };

  # ---------------- Drivers ----------------
  # GPU
  # https://wiki.nixos.org/w/index.php?title=Jellyfin&mobileaction=toggle_view_desktop#VAAPI_and_Intel_QSV
  # New drivers so iHD
  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [
      intel-media-driver # For Broadwell (2014) or newer processors. LIBVA_DRIVER_NAME=iHD
    ];
  };

  # For integrated camera.
  hardware.ipu6 = {
    enable = true;
    platform = "ipu6ep";
  };

  environment.sessionVariables = {
    LIBVA_DRIVER_NAME = "iHD";
  };

  users.users.gquetel = {
    isNormalUser = true;
    description = "gquetel";
    extraGroups = [
      "networkmanager"
      "wheel"
      "docker"
      "video"
    ];
  };

  # ---------------- Custom modules ----------------
  hm.enable = true;

  #  ---------------- Begin SLOP ----------------
  # For some reason at some start-up my up/down keys stopped working correctly.
  # I asked claude-code to fix it and the following made the trick. I didn't take
  # the time to check if everything added here is necessary...

  # Scylla's keyboard sends Prior/Next scancodes for the up/down arrow keys
  # (Num Lock is active at the firmware level with no physical key to toggle it).
  # These XKB files remap Prior→Up and Next→Down at the user session level.
  home-manager.users.gquetel =
    { ... }:
    {
      home.file = {
        ".config/xkb/symbols/fixkeys".text = ''
          partial alphanumeric_keys
          xkb_symbols "fixkeys" {
            key <PGUP> { [ Up,   Prior ] };
            key <PGDN> { [ Down, Next  ] };
          };
        '';
        # Include system rules first, then register the custom option
        ".config/xkb/rules/evdev".text = ''
          ! include %S/evdev

          ! option    = symbols
            fixkeys   = +fixkeys(fixkeys)
        '';
        # XML so GNOME recognises the option name
        ".config/xkb/rules/evdev.xml".text = ''
          <?xml version="1.0" encoding="UTF-8"?>
          <!DOCTYPE xkbConfigRegistry SYSTEM "xkb.dtd">
          <xkbConfigRegistry version="1.1">
            <optionList>
              <group allowMultipleSelection="true">
                <configItem>
                  <name>fixkeys</name>
                  <description>Remap PgUp/PgDn to Up/Down arrow keys</description>
                </configItem>
              </group>
            </optionList>
          </xkbConfigRegistry>
        '';
      };
      dconf.settings."org/gnome/desktop/input-sources".xkb-options = [ "fixkeys" ];
    };
  #  ---------------- End SLOP ----------------

  # ---------------- Custom services  ----------------
  environment.systemPackages = with pkgs; [
    gnome-tweaks
    gpu-screen-recorder-gtk # Recording App
    # allows to see battery usage for my logitech headset.
    # sudo headsetcontrol -b
    headsetcontrol

  ];
  programs.gpu-screen-recorder.enable = true;

  # Below, options needed to use the fingerprint reader of scylla computer.
  services.fprintd.enable = true;
  programs._1password.enable = true;
  programs._1password-gui = {
    enable = true;
    polkitPolicyOwners = [ "gquetel" ];
  };

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "24.11"; # Did you read the comment?

}
