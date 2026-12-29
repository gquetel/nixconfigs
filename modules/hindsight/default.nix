{
  lib,
  config,
  pkgs,
  ...
}:
# Self-hosted Hindsight (https://hindsight.vectorize.io): shared agent memory
# for Hermes, Claude Code and Codex.

# Runs rootless: a dedicated `hindsight` system user owns the API
# The API is published on loopback and the host nginx exposes it to the tailnet only.
# The Web UI allows to vizualize memory and delegates login to dex.

# A few decisions were taken here:
# `reflect` is the operation that is synchronous and needs to be fast. Using luj's
# deepseek was too slow / inconsistent. We make these calls to any model
# with fast inference we have access to. Right now, mistral.
# Everything that can be done asynchronous is using the slower deepseek model (we don't care that it's long).
let
  cfg = config.hindsight;

  user = "hindsight";
  home = "/var/lib/hindsight";
  netName = "hindsight-net";

  # Images pinned by digest. Re-resolve with
  # `skopeo inspect --format '{{.Digest}}' docker://<ref>` when bumping.
  images = {
    api = "ghcr.io/vectorize-io/hindsight-api:1.4.1@sha256:1725126377c91ae634eb2cdac6056f9344402780e89bbbc1b05b9df11b2b70fc";
    ui = "ghcr.io/vectorize-io/hindsight-control-plane:1.4.1@sha256:2916acd0ef1c4a66c5f90e7ea76427a004970a68c74f5f6cf1806b36141f3d06";
    db = "docker.io/pgvector/pgvector:0.8.1-pg17@sha256:3e8b3adfd27b5707128f60956f62a793c3c9326ea8cfaf0eab7adccb5d700b21";
    oauth2Proxy = "quay.io/oauth2-proxy/oauth2-proxy:v7.15.5@sha256:8498b0d0ef0a7b29686414000a08aee467f02d0299c9ed1e006a8f33fc017916";
  };

  envFile = config.age.secrets."hindsight.env".path;

  # First subordinate UID and GID of the hindsight user.
  subIdStart = 231072;

  inherit (import ../../llms.nix) luj mistral;

  # Reflect answers the user, so it uses the fast Mistral. The other LLM tasks
  # run in the background on the slow DeepSeek, with long timeouts.
  inference = {
    # Default settings suited for slow, asynchrone inference.
    HINDSIGHT_API_LLM_PROVIDER = "deepseek";
    HINDSIGHT_API_LLM_BASE_URL = luj.deepseek.url;
    HINDSIGHT_API_LLM_MODEL = luj.deepseek.model;
    # So, we don't want many queries to be sent at the same time (8 is a bit randomly choosen). But most importantly, we don't want to put too little LLM MAX CONCURRENT value because if we are retaining / consolidating, reflects done at the same time are queued. 
    HINDSIGHT_API_LLM_MAX_CONCURRENT = "8";
    HINDSIGHT_API_RETAIN_LLM_MAX_CONCURRENT = "2";
    HINDSIGHT_API_CONSOLIDATION_LLM_MAX_CONCURRENT = "2";
    HINDSIGHT_API_LLM_TIMEOUT = "1800";

    # Reflect needs to be fast as it's synchronous. We use mistral model (and define a few model specific options)
    HINDSIGHT_API_REFLECT_LLM_PROVIDER = "litellm";
    HINDSIGHT_API_REFLECT_LLM_BASE_URL = mistral.flash.url;
    HINDSIGHT_API_REFLECT_LLM_MODEL = "mistral/${mistral.flash.model}";
    HINDSIGHT_API_REFLECT_LLM_REASONING_EFFORT = "low";
    HINDSIGHT_API_REFLECT_LLM_MAX_CONCURRENT = "4";
    HINDSIGHT_API_REFLECT_LLM_TIMEOUT = "120";
    HINDSIGHT_API_LLM_TEMPERATURE_REFLECT = "none";
    # Should be below nginx timout
    HINDSIGHT_API_REFLECT_WALL_TIMEOUT = "540";

    # Mental model refresh on DeepSeek. Without this block, it uses reflect.
    HINDSIGHT_API_MENTAL_MODEL_REFRESH_LLM_PROVIDER = "deepseek";
    HINDSIGHT_API_MENTAL_MODEL_REFRESH_LLM_BASE_URL = luj.deepseek.url;
    HINDSIGHT_API_MENTAL_MODEL_REFRESH_LLM_MODEL = luj.deepseek.model;
    HINDSIGHT_API_MENTAL_MODEL_REFRESH_LLM_MAX_CONCURRENT = "1";
    HINDSIGHT_API_MENTAL_MODEL_REFRESH_LLM_TIMEOUT = "1800";

    # Embeddings and reranker, used by recall.
    HINDSIGHT_API_EMBEDDINGS_PROVIDER = "openai";
    HINDSIGHT_API_EMBEDDINGS_OPENAI_BASE_URL = luj.embedding.url;
    HINDSIGHT_API_EMBEDDINGS_OPENAI_MODEL = luj.embedding.model;
    HINDSIGHT_API_EMBEDDINGS_OPENAI_DIMENSIONS = "1024";
    HINDSIGHT_API_EMBEDDINGS_RETRY_BUDGET = "5";
    HINDSIGHT_API_RERANKER_PROVIDER = "litellm";
    HINDSIGHT_API_RERANKER_LITELLM_API_BASE = luj.reranker.url;
    HINDSIGHT_API_RERANKER_LITELLM_MODEL = luj.reranker.model;
    HINDSIGHT_API_RERANKER_LITELLM_TIMEOUT = "10";
    HINDSIGHT_API_RERANKER_RETRY_BUDGET = "5";
    HINDSIGHT_API_RERANKER_1_PROVIDER = "rrf";
    HINDSIGHT_API_RERANKER_MAX_CANDIDATES = "50";
  };

  uiEnvFile = config.age.secrets."hindsight-ui.env".path;

  allowedEmails = pkgs.writeText "hindsight-allowed-emails" (lib.concatLines cfg.ui.allowedEmails);

  network = [ "${netName}.network" ];
  hardening = [ "--security-opt=no-new-privileges" ];

  caBundle = "/etc/ssl/certs/ca-certificates.crt";

  # We make IpV6 be used first because we don't have IPV4.
  gaiConf = pkgs.writeText "gai.conf" ''
    label ::1/128 0
    label ::/0 1
    label 2002::/16 2
    label ::/96 3
    label ::ffff:0:0/96 4
    label fec0::/10 5
    label fc00::/7 1
    label 2001:0::/32 7
  '';

  containers = {
    hindsight-db = {
      image = images.db;
      environment = {
        POSTGRES_USER = "hindsight";
        POSTGRES_DB = "hindsight";
        PGDATA = "/var/lib/postgresql/data";
      };
      environmentFile = [ envFile ];
      volumes = [ "pgdata:/var/lib/postgresql/data" ];
      inherit network;
      extraPodmanArgs = hardening;
    };

    hindsight-api = {
      image = images.api;
      environment = {
        HINDSIGHT_API_VECTOR_EXTENSION = "pgvector";
        HINDSIGHT_API_TENANT_EXTENSION = "hindsight_api.extensions.builtin.tenant:ApiKeyTenantExtension";
        HINDSIGHT_API_WORKER_ID = "vapula";
        SSL_CERT_FILE = caBundle;
        REQUESTS_CA_BUNDLE = caBundle;
      }
      // inference;
      environmentFile = [ envFile ];
      volumes = [
        "${caBundle}:${caBundle}:ro"
        "${gaiConf}:/etc/gai.conf:ro"
      ];
      ports = [ "127.0.0.1:${toString cfg.port}:8888" ];
      inherit network;
      extraPodmanArgs = hardening;
      extraConfig.Unit = {
        After = [ "podman-hindsight-db.service" ];
        Wants = [ "podman-hindsight-db.service" ];
      };
    };

    hindsight-control-plane = {
      image = images.ui;
      environment.HINDSIGHT_CP_DATAPLANE_API_URL = "http://hindsight-api:8888";
      environmentFile = [ uiEnvFile ];
      inherit network;
      extraPodmanArgs = hardening;
      extraConfig.Unit = {
        After = [ "podman-hindsight-api.service" ];
        Wants = [ "podman-hindsight-api.service" ];
      };
    };

    hindsight-oauth2-proxy = {
      image = images.oauth2Proxy;
      environment = {
        OAUTH2_PROXY_PROVIDER = "oidc";
        OAUTH2_PROXY_OIDC_ISSUER_URL = "https://dex.mesh.gq";
        OAUTH2_PROXY_CLIENT_ID = "hindsight";
        OAUTH2_PROXY_SCOPE = "openid email profile";
        OAUTH2_PROXY_REDIRECT_URL = "https://${cfg.ui.host}/oauth2/callback";
        OAUTH2_PROXY_AUTHENTICATED_EMAILS_FILE = "/etc/oauth2-proxy/emails";
        OAUTH2_PROXY_HTTP_ADDRESS = "0.0.0.0:4180";
        OAUTH2_PROXY_UPSTREAMS = "http://hindsight-control-plane:9999";
        OAUTH2_PROXY_REVERSE_PROXY = "true";
        OAUTH2_PROXY_SKIP_PROVIDER_BUTTON = "true";
        # Reflect from the UI can run up to REFLECT_WALL_TIMEOUT; the default is 30s.
        OAUTH2_PROXY_UPSTREAM_TIMEOUT = "540s";
        SSL_CERT_FILE = caBundle;
      };
      environmentFile = [ uiEnvFile ];
      volumes = [
        "${caBundle}:${caBundle}:ro"
        "${allowedEmails}:/etc/oauth2-proxy/emails:ro"
      ];
      ports = [ "127.0.0.1:${toString cfg.ui.port}:4180" ];
      inherit network;
      extraPodmanArgs = hardening;
      extraConfig.Unit = {
        After = [ "podman-hindsight-control-plane.service" ];
        Wants = [ "podman-hindsight-control-plane.service" ];
      };
    };
  };
in
{
  options.hindsight = with lib; {
    enable = mkEnableOption "self-hosted Hindsight agent memory";

    host = mkOption {
      type = types.str;
      default = "hindsight.mesh.gq";
      description = "Tailnet-internal hostname serving the API.";
    };

    port = mkOption {
      type = types.port;
      default = 8888;
      description = "Loopback port the API container is published on.";
    };

    ui.host = mkOption {
      type = types.str;
      default = "hindsight-ui.mesh.gq";
      description = "Tailnet-internal hostname serving the Control Plane.";
    };

    ui.port = mkOption {
      type = types.port;
      default = 9999;
      description = "Loopback port the Control Plane's oauth2-proxy is published on.";
    };

    ui.allowedEmails = mkOption {
      type = types.listOf types.str;
      default = [ "gquetel@mail.foo.gq" ];
      description = "Dex identities allowed to reach the Control Plane.";
    };
  };

  config = lib.mkIf cfg.enable {
    virtualisation.podman.enable = true;
    users.groups.${user} = { };
    users.users.${user} = {
      isSystemUser = true;
      group = user;
      inherit home;
      createHome = true;
      linger = true;
      subUidRanges = [
        {
          startUid = subIdStart;
          count = 65536;
        }
      ];
      subGidRanges = [
        {
          startGid = subIdStart;
          count = 65536;
        }
      ];
    };

    home-manager.useGlobalPkgs = true;
    home-manager.useUserPackages = true;
    home-manager.users.${user} = {
      home.stateVersion = "25.05";
      services.podman = {
        enable = true;
        # IPv6 egress: the LLM endpoint may answer on IPv6 only.
        networks.${netName}.extraConfig = {
          Network.IPv6 = true;
          # At boot, waiting for the user namespace can take more than the
          # default 15s. If the network unit fails, no container starts.
          Service.TimeoutStartSec = 120;
        };
        inherit containers;
      };
    };

    tailnet.vhosts.${cfg.host} = {
      recommendedProxySettings = true;
      proxyPass = "http://127.0.0.1:${toString cfg.port}";
      extraConfig = ''
        # Session transcripts are sent whole on retain.
        client_max_body_size 50m;
        # Reflect calls wait on the LLM.
        proxy_read_timeout 10m;
      '';
    };

    tailnet.vhosts.${cfg.ui.host} = {
      recommendedProxySettings = true;
      proxyPass = "http://127.0.0.1:${toString cfg.ui.port}";
      # Same reason as the oauth2-proxy upstream timeout.
      extraConfig = "proxy_read_timeout 10m;";
    };

    age.secrets."hindsight.env" = {
      file = ../../secrets/hindsight.env.age;
      owner = user;
      group = user;
    };

    age.secrets."hindsight-ui.env" = {
      file = ../../secrets/hindsight-ui.env.age;
      owner = user;
      group = user;
    };
  };
}
