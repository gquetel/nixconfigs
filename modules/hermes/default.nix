{
  lib,
  config,
  pkgs,
  inputs,
  ...
}:
# Hermes Agent and its messaging gateway, which serves the Webapp, from Hermes'
# own NixOS module. The Webapp signs in against dex through Hermes' own OIDC
# plugin, which has no allowlist: every dex account can sign in.
let
  cfg = config.hermes;
  hermesCfg = config.services.hermes-agent;
  hermesFlake = builtins.getFlake "github:NousResearch/hermes-agent/${inputs.hermes-agent.revision}";

  webappPort = 9119;

  python = hermesCfg.package.python.pkgs;
in
{
  imports = [ hermesFlake.nixosModules.default ];

  options.hermes = with lib; {
    enable = mkEnableOption "Hermes Agent and its Webapp";

    host = mkOption {
      type = types.str;
      default = "hermes.mesh.gq";
      description = "Tailnet-internal hostname serving the UI.";
    };

    dedala.enable = mkEnableOption ''
      the Dedala plugin, which serves the agent to the Dedala iPhone app
      through relay.dedala.app. Its relay token lives in config.yaml
    '';

    plane.enable = mkEnableOption ''
      secrets/hermes-plane-token.age as an extra environment file, holding the
      Plane API token and whatever else the agent needs to reach the instance
    '';
  };

  config = lib.mkIf cfg.enable {
    services.hermes-agent = {
      enable = true;
      addToSystemPackages = true;
      # Upstream builds report 0.0.0, which fails the requires_hermes check of plugins.
      package = hermesFlake.packages.${pkgs.stdenv.hostPlatform.system}.default.override {
        version = lib.removePrefix "v" inputs.hermes-agent.version;
      };
      settings = {
        # The module links each plugin under this prefix.
        memory.provider = "nix-managed-hindsight";
        webapp = {
          enabled = true;
          host = "127.0.0.1";
          port = webappPort;
          # Turns on the sign-in gate on the loopback bind.
          public_url = "https://${cfg.host}";
        };
        dashboard.oauth.self_hosted = {
          issuer = "https://dex.mesh.gq";
          client_id = "hermes";
        };
      };

      # Later files win on duplicate keys.
      environmentFiles = [
        config.age.secrets.hermes-env.path
      ]
      ++ lib.optional cfg.plane.enable config.age.secrets.hermes-plane-token.path
      ++ [ config.age.secrets.hermes-dashboard-env.path ];

      # Hindsight memory, pinned at the commit of Hermes' plugin catalog.
      extraPlugins = [
        (pkgs.fetchFromGitHub {
          name = "hindsight";
          owner = "vectorize-io";
          repo = "hindsight";
          rev = "f14cc1eb5624b0374cb4d82768eb2e0b9c21ae24";
          rootDir = "hindsight-integrations/hermes";
          hash = "sha256-aT9DC6WjsYehRK8UCkkbSojSwGnUR5ubuPvNdOEaMik=";
        })
      ]
      ++ [
        (pkgs.fetchFromGitHub {
          name = "claude-subscription-directsdk";
          owner = "NousResearch";
          repo = "hermes-official-plugins";
          rev = "53b5b5b543e65c27c110bb985a7b36117d85274e";
          rootDir = "claude-subscription-directsdk";
          hash = "sha256-DYUmDom/tt+UIUEW7BWNV/Ni+3y9sfRy3ySy+gsLIVQ=";
        })
      ]
      ++ lib.optional cfg.dedala.enable (
        pkgs.runCommandLocal "dedala" { } "cp -r ${inputs.dedala}/plugin/dedala $out"
      );

      # Only packages that Hermes does not ship as the build fails on a duplicate.
      extraPythonPackages = [
        (python.callPackage ../../packages/hindsight-client { })
      ]
      ++ lib.optionals cfg.dedala.enable [
        python.uharfbuzz
        python.fonttools
        python.wasmtime
      ];

      # Tools the agent may run.
      extraPackages = with pkgs; [
        gh
        openssh
        findutils
        gnugrep
        gnused
        gnutar
        gzip
        curl
        jq
        ripgrep
        nodejs
        python3
        uv
        nix-update
        (pkgs.callPackage ../../packages/llm-agents { inherit inputs; })."claude-code"
      ];
    };

    # Upstream sets HERMES_MANAGED=true, which makes the Webapp
    # refuse every config save...
    systemd.services.hermes-agent.environment.HERMES_MANAGED = lib.mkForce "false";

    # This allows to do passwordless sudo hermes
    security.sudo.extraRules = [
      {
        users = [ "gquetel" ];
        runAs = hermesCfg.user;
        commands = [
          {
            command = "/run/current-system/sw/bin/hermes";
            options = [
              "NOPASSWD"
              "SETENV"
            ];
          }
        ];
      }
    ];

    age.secrets.hermes-env.file = ../../secrets/hermes.env.age;
    age.secrets.hermes-dashboard-env.file = ../../secrets/hermes-dashboard.env.age;
    age.secrets.hermes-plane-token = lib.mkIf cfg.plane.enable {
      file = ../../secrets/hermes-plane-token.age;
    };
    tailnet.vhosts.${cfg.host} = {
      proxyPass = "http://127.0.0.1:${toString webappPort}";
      # Agent events and terminals stream over websockets.
      proxyWebsockets = true;
      extraConfig = ''
        proxy_buffering off;
        proxy_read_timeout 1d;
        client_max_body_size 0;
      '';
    };
  };
}
