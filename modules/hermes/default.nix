{
  lib,
  config,
  pkgs,
  inputs,
  ...
}:
# Hermes Agent, its web dashboard and messaging gateway, from Hermes' own
# NixOS module. This file adds the login in front of the dashboard using dex.
let
  cfg = config.hermes;
  hermesCfg = config.services.hermes-agent;
  hermesFlake = builtins.getFlake "github:NousResearch/hermes-agent/${inputs.hermes-agent.revision}";

  # Binding to loopback disables Hermes' own auth gate and makes it reject any
  # Host or Origin that isn't loopback. Both headers are rewritten below.
  loopbackOrigin = "http://127.0.0.1:${toString hermesCfg.backend.port}";

  python = hermesCfg.package.python.pkgs;
in
{
  imports = [ hermesFlake.nixosModules.default ];

  options.hermes = with lib; {
    enable = mkEnableOption "Hermes Agent web dashboard";

    host = mkOption {
      type = types.str;
      default = "hermes.mesh.gq";
      description = "Tailnet-internal hostname serving the UI.";
    };

    authPort = mkOption {
      type = types.port;
      default = 9118;
      description = "Loopback port oauth2-proxy listens on.";
    };

    allowedEmails = mkOption {
      type = types.listOf types.str;
      default = [ "gquetel@mail.foo.gq" ];
      description = "Dex identities allowed to reach the dashboard.";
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
      backend.mode = "dashboard";
      # The module links each plugin under this prefix.
      settings.memory.provider = "nix-managed-hindsight";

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
        unstable.uv
        nix-update
      ];
    };

    # Upstream sets HERMES_MANAGED=true, which makes the dashboard
    # refuse every config save...
    systemd.services.hermes-agent.environment.HERMES_MANAGED = lib.mkForce "false";
    systemd.services.hermes-backend.environment.HERMES_MANAGED = lib.mkForce "false";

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

    systemd.services.oauth2-proxy = {
      after = [ "tailscale-online.service" ];
      requires = [ "tailscale-online.service" ];
    };

    services.oauth2-proxy = {
      enable = true;
      provider = "oidc";
      oidcIssuerUrl = "https://dex.mesh.gq";
      clientID = "hermes";
      clientSecretFile = config.age.secrets.dex-hermes-secret.path;
      scope = "openid email profile";
      redirectURL = "https://${cfg.host}/oauth2/callback";
      httpAddress = "http://127.0.0.1:${toString cfg.authPort}";
      upstream = [ loopbackOrigin ];
      email.addresses = lib.concatStringsSep "\n" cfg.allowedEmails;
      reverseProxy = true;
      passBasicAuth = false;

      passHostHeader = false;
      trustedProxyIP = [
        "127.0.0.1"
        "::1"
      ];
      cookie = {
        secure = true;
        secretFile = config.age.secrets.hermes-cookie-secret.path;
      };
      extraConfig = {
        skip-provider-button = true;
        flush-interval = "100ms";
      };
    };

    age.secrets.dex-hermes-secret.file = ../../secrets/dex-hermes-secret.age;
    age.secrets.hermes-cookie-secret.file = ../../secrets/hermes-cookie-secret.age;
    age.secrets.hermes-env.file = ../../secrets/hermes.env.age;
    age.secrets.hermes-dashboard-env.file = ../../secrets/hermes-dashboard.env.age;
    age.secrets.hermes-plane-token = lib.mkIf cfg.plane.enable {
      file = ../../secrets/hermes-plane-token.age;
    };
    tailnet.vhosts.${cfg.host} = {
      proxyPass = "http://127.0.0.1:${toString cfg.authPort}";
      # Agent events and terminals stream over websockets.
      proxyWebsockets = true;
      extraConfig = ''
        # The browser sends the public host; Hermes only accepts loopback.
        proxy_set_header Origin ${loopbackOrigin};

        proxy_buffering off;
        proxy_read_timeout 1d;
        client_max_body_size 0;
      '';
    };
  };
}
