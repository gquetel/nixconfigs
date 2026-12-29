{
  lib,
  config,
  pkgs,
  ...
}:
# Self-hosted AiSOC (https://github.com/beenuar/AiSOC): LLM triage of intrusion alerts
# Runs as rootless containers of the `aisoc` user.
let
  cfg = config.aisoc;

  user = "aisoc";
  home = "/var/lib/aisoc";
  stack = "${home}/stack";
  netName = "aisoc-net";
  domain = "aisoc.mesh.gq";
  webPort = 3010;
  dexUrl = "https://dex.mesh.gq";
  inherit (import ../../llms.nix) luj;
  llmUrl = luj.deepseek.url;
  llmModel = "openai/${luj.deepseek.model}";

  # CAs to trust, some public ones and our step ca one.
  caBundle = pkgs.runCommand "aisoc-ca-bundle.pem" { } ''
    cat ${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt ${../step-ca/roots.pem} > $out
  '';
  caEnv.SSL_CERT_FILE = "/etc/aisoc/ca-bundle.pem";
  caVolume = "${caBundle}:/etc/aisoc/ca-bundle.pem:ro";
  indexerHost = config.machine.meta.ipTailscale;

  # Upstream version of AiSOC. Images and sources must use the same commit.
  pin = lib.importJSON ./image.json;
  src = pkgs.fetchFromGitHub {
    owner = "beenuar";
    repo = "AiSOC";
    inherit (pin) rev;
    hash = pin.srcHash;
  };
  image =
    name: "ghcr.io/beenuar/aisoc-${name}:sha-${builtins.substring 0 7 pin.rev}@${pin.digests.${name}}";

  envFile = config.age.secrets."aisoc.env".path;
  # Secrets of aisoc.env and Dex. Hex only: they go into URLs.
  secretNames = [
    "OIDC_CLIENT_SECRET"
    "AISOC_ADMIN_PASSWORD"
    "POSTGRES_PASSWORD"
    "AISOC_APP_DB_PASSWORD"
    "REDIS_PASSWORD"
    "SECRET_KEY"
    "JWT_SECRET"
    "METRICS_TOKEN"
    "AISOC_CREDENTIAL_KEY"
    "AISOC_SERVICE_TOKEN"
    "AISOC_ACTIONS_SERVICE_TOKEN"
    "AISOC_AGENTS_SERVICE_TOKEN"
    "AISOC_REALTIME_JWT_SECRET"
    "REALTIME_INTERNAL_TOKEN"
    "LITELLM_MASTER_KEY"
    "OPENAI_API_KEY"
  ];
  # A reference to a secret, replaced by aisoc-setup.
  s = name: "\${${name}}";
  # Pass the listed secrets unchanged.
  pass = names: lib.genAttrs names s;

  dbUrl = "postgresql+asyncpg://aisoc_app:${s "AISOC_APP_DB_PASSWORD"}@postgres:5432/aisoc";
  redisUrl = db: "redis://:${s "REDIS_PASSWORD"}@redis:6379/${db}";
  llmGateway = "http://litellm:4000/v1";
  # The only private address AiSOC can reach: the Wazuh indexer.
  ssrfAllow.AISOC_SSRF_ALLOW_HOSTS = indexerHost;

  appEnv = {
    ENVIRONMENT = "production";
    # Postgres and Kafka stay on the container network, without TLS.
    AISOC_ALLOW_CLEARTEXT_DB = "1";
    AISOC_ALLOW_CLEARTEXT_KAFKA = "1";
    AISOC_PUBLISHED_BIND_ADDRS = "127.0.0.1";
    KAFKA_BOOTSTRAP_SERVERS = "kafka:29092";
  };

  # The api environment, also used by aisoc-migrate.
  apiEnv =
    appEnv
    // {
      CORE_API_URL = "http://api:8000";
      FUSION_SERVICE_URL = "http://fusion:8003";
      CONNECTORS_SERVICE_URL = "http://connectors:8003";
      THREATINTEL_SERVICE_URL = "http://threatintel:8005";
      AISOC_ACTIONS_BASE_URL = "http://actions:8085";
      QDRANT_URL = "http://qdrant:6333";
      LLM_GATEWAY_URL = llmGateway;
      AISOC_CONSOLE_URL = "https://${domain}";
      # Login through Dex. Password login stays for the admin account only.
      SSO_ENABLED = "true";
      SSO_LOCAL_ADMIN_ONLY = "true";
      SSO_LOGIN_LABEL = "Continue with Dex";
      OIDC_ISSUER = dexUrl;
      OIDC_CLIENT_ID = "aisoc";
      OIDC_REDIRECT_URI = "https://${domain}/auth/oidc/callback";
    }
    // ssrfAllow;
  apiSecrets =
    pass [
      "AISOC_APP_DB_PASSWORD"
      "SECRET_KEY"
      "JWT_SECRET"
      "METRICS_TOKEN"
      "AISOC_CREDENTIAL_KEY"
      "AISOC_SERVICE_TOKEN"
      "AISOC_ACTIONS_SERVICE_TOKEN"
      "AISOC_AGENTS_SERVICE_TOKEN"
      "AISOC_REALTIME_JWT_SECRET"
      "REALTIME_INTERNAL_TOKEN"
      "LITELLM_MASTER_KEY"
      "OIDC_CLIENT_SECRET"
    ]
    // {
      DATABASE_URL = dbUrl;
      DATABASE_MIGRATION_URL = "postgresql+asyncpg://aisoc:${s "POSTGRES_PASSWORD"}@postgres:5432/aisoc";
      REDIS_URL = redisUrl "0";
    };

  network = [ "${netName}.network" ];
  hardening = [ "--security-opt=no-new-privileges" ];

  depUnits = names: map (n: "podman-aisoc-${n}.service") names;

  # One container. `deps` start first, and `requires` must also succeed.
  mkContainer =
    name:
    {
      image,
      secrets ? { },
      deps ? [ ],
      requires ? [ ],
      service ? { },
      extraPodmanArgs ? [ ],
      ...
    }@args:
    lib.nameValuePair "aisoc-${name}" (
      builtins.removeAttrs args [
        "secrets"
        "deps"
        "requires"
        "service"
      ]
      // {
        inherit network;
        networkAlias = [ name ];
        environmentFile = lib.optional (secrets != { }) "${stack}/${name}.env";
        extraPodmanArgs = hardening ++ extraPodmanArgs;
        extraConfig = {
          Unit = {
            After = [ "aisoc-setup.service" ] ++ depUnits (deps ++ requires);
            Requires = [ "aisoc-setup.service" ] ++ depUnits requires;
            Wants = depUnits deps;
          };
          # The first start pulls the image.
          Service = {
            TimeoutStartSec = 900;
          }
          // service;
        };
      }
    );

  services = {
    postgres = {
      image = pin.deps.postgres;
      environment = {
        POSTGRES_DB = "aisoc";
        POSTGRES_USER = "aisoc";
      };
      secrets = pass [
        "POSTGRES_PASSWORD"
        "AISOC_APP_DB_PASSWORD"
      ];
      # The init scripts apply the migrations and make the runtime role on
      # the first start.
      volumes = [
        "postgres_data:/var/lib/postgresql/data"
        "${src}/infra/postgres/initdb:/docker-entrypoint-initdb.d:ro"
        "${src}/services/api/migrations:/aisoc/migrations:ro"
      ];
    };

    redis = {
      image = pin.deps.redis;
      exec = "redis-server /usr/local/etc/redis/redis.conf";
      volumes = [
        "redis_data:/data"
        "${stack}/redis.conf:/usr/local/etc/redis/redis.conf:ro"
      ];
    };

    zookeeper = {
      image = pin.deps.zookeeper;
      environment = {
        ZOOKEEPER_CLIENT_PORT = "2181";
      };
      volumes = [
        "zookeeper_data:/var/lib/zookeeper/data"
        "zookeeper_log:/var/lib/zookeeper/log"
      ];
    };

    kafka = {
      image = pin.deps.kafka;
      environment = {
        KAFKA_BROKER_ID = "1";
        KAFKA_ZOOKEEPER_CONNECT = "zookeeper:2181";
        KAFKA_ADVERTISED_LISTENERS = "PLAINTEXT://kafka:29092,PLAINTEXT_HOST://localhost:9092";
        KAFKA_LISTENER_SECURITY_PROTOCOL_MAP = "PLAINTEXT:PLAINTEXT,PLAINTEXT_HOST:PLAINTEXT";
        KAFKA_INTER_BROKER_LISTENER_NAME = "PLAINTEXT";
        KAFKA_OFFSETS_TOPIC_REPLICATION_FACTOR = "1";
      };
      volumes = [ "kafka_data:/var/lib/kafka/data" ];
      extraPodmanArgs = [ "--memory=1536m" ];
      deps = [ "zookeeper" ];
    };

    qdrant = {
      image = pin.deps.qdrant;
      volumes = [ "qdrant_data:/qdrant/storage" ];
    };

    # Applies the new SQL migrations. In production the api does not do it.
    migrate = {
      image = image "core-api";
      exec = "python -m app.scripts.run_migrations";
      environment = apiEnv;
      secrets = apiSecrets;
      deps = [ "postgres" ];
      service = {
        Type = "oneshot";
        RemainAfterExit = true;
        # Postgres can be still starting.
        Restart = "on-failure";
        RestartSec = 10;
      };
    };

    api = {
      image = image "core-api";
      # The api reaches Dex.
      environment = apiEnv // caEnv;
      secrets = apiSecrets;
      volumes = [
        "plugins:/opt/aisoc/plugins"
        "plugin_keys:/opt/aisoc/plugin-keys"
        caVolume
      ];
      deps = [
        "postgres"
        "redis"
        "kafka"
        "qdrant"
      ];
      requires = [ "migrate" ];
    };

    # Makes the admin account and the Dex SSO connection.
    bootstrap = {
      image = image "core-api";
      exec = "python /etc/aisoc/bootstrap.py";
      environment = apiEnv // {
        AISOC_ADMIN_EMAIL = "admin@aisoc.internal";
        AISOC_SSO_DOMAIN = cfg.ssoDomain;
      };
      secrets = apiSecrets // pass [ "AISOC_ADMIN_PASSWORD" ];
      volumes = [ "${./bootstrap.py}:/etc/aisoc/bootstrap.py:ro" ];
      deps = [ "api" ];
      service = {
        Type = "oneshot";
        RemainAfterExit = true;
        # The api can be still starting: then the script fails.
        Restart = "on-failure";
        RestartSec = 30;
      };
    };

    ingest-worker = {
      image = image "ingest";
      environment = appEnv // {
        ENV = "production";
        ATTCK_DATA_PATH = "/app/data/enterprise-attack.json";
        AISOC_GRAPH_ENABLED = "false";
      };
      secrets = {
        REDIS_URL = redisUrl "1";
        DATABASE_DSN = "postgres://aisoc_app:${s "AISOC_APP_DB_PASSWORD"}@postgres:5432/aisoc?sslmode=disable";
      }
      // pass [
        "JWT_SECRET"
        "AISOC_SERVICE_TOKEN"
      ];
      deps = [
        "kafka"
        "postgres"
      ];
    };

    fusion = {
      image = image "fusion";
      environment = appEnv // {
        AISOC_LAKE_WRITER_ENABLED = "false";
      };
      secrets = {
        REDIS_URL = redisUrl "3";
        DATABASE_URL = dbUrl;
      }
      // pass [
        "SECRET_KEY"
        "AISOC_SERVICE_TOKEN"
      ];
      deps = [
        "postgres"
        "redis"
        "kafka"
      ];
    };

    agents = {
      image = image "agents";
      environment =
        appEnv
        // {
          CORE_API_URL = "http://api:8000";
          REALTIME_URL = "http://realtime:4000";
          QDRANT_URL = "http://qdrant:6333";
          LLM_GATEWAY_URL = llmGateway;
          OPENAI_MODEL = "aisoc-summary";
          ATTCK_DATA_PATH = "/app/data/enterprise-attack.json";
          # The LLM endpoint is slow; the upstream default is 120.
          AISOC_INVESTIGATION_MAX_SECONDS = "600";
        }
        // ssrfAllow;
      secrets = {
        DATABASE_URL = dbUrl;
        REDIS_URL = redisUrl "4";
      }
      // pass [
        "METRICS_TOKEN"
        "SECRET_KEY"
        "AISOC_SERVICE_TOKEN"
        "AISOC_ACTIONS_SERVICE_TOKEN"
        "AISOC_AGENTS_SERVICE_TOKEN"
        "REALTIME_INTERNAL_TOKEN"
        "LITELLM_MASTER_KEY"
      ];
      deps = [
        "postgres"
        "redis"
        "kafka"
        "litellm"
      ];
    };

    actions = {
      image = image "actions";
      environment = appEnv // {
        CORE_API_URL = "http://api:8000";
      };
      secrets = {
        REDIS_URL = redisUrl "5";
        DATABASE_URL = dbUrl;
      }
      // pass [ "AISOC_ACTIONS_SERVICE_TOKEN" ];
      deps = [
        "redis"
        "kafka"
      ];
    };

    connectors = {
      image = image "connectors";
      environment =
        appEnv
        // {
          PORT = "8003";
          CORE_API_URL = "http://api:8000";
        }
        // caEnv
        // ssrfAllow;
      secrets = {
        REDIS_URL = redisUrl "6";
        DATABASE_URL = dbUrl;
      }
      // pass [
        "SECRET_KEY"
        "AISOC_SERVICE_TOKEN"
        "AISOC_CREDENTIAL_KEY"
      ];
      volumes = [ caVolume ];
      deps = [
        "kafka"
        "redis"
      ];
    };

    threatintel = {
      image = image "threatintel";
      environment = appEnv // {
        QDRANT_URL = "http://qdrant:6333";
      };
      secrets = {
        REDIS_URL = redisUrl "7";
      }
      // pass [
        "SECRET_KEY"
        "AISOC_SERVICE_TOKEN"
      ];
      deps = [
        "redis"
        "kafka"
        "qdrant"
      ];
    };

    realtime = {
      image = image "realtime";
      environment = {
        KAFKA_BOOTSTRAP_SERVERS = "kafka:29092";
        PORT = "4000";
      };
      secrets = {
        REDIS_URL = "redis://:${s "REDIS_PASSWORD"}@redis:6379";
      }
      // pass [
        "REDIS_PASSWORD"
        "AISOC_REALTIME_JWT_SECRET"
        "REALTIME_INTERNAL_TOKEN"
      ];
      deps = [
        "redis"
        "kafka"
      ];
    };

    # All AiSOC model names use the same LLM.
    litellm = {
      image = pin.deps.litellm;
      entrypoint = ''["python", "/etc/litellm/start.py"]'';
      exec = "--config /etc/litellm/config.yaml --port 4000";
      environment = {
        AISOC_LLM_API_BASE = llmUrl;
        AISOC_LLM_MODEL_FAST = llmModel;
        AISOC_LLM_MODEL_DEEP = llmModel;
        AISOC_LITELLM_REQUEST_TIMEOUT = "300";
      };
      secrets = pass [
        "LITELLM_MASTER_KEY"
        "OPENAI_API_KEY"
      ];
      volumes = [
        "${src}/infra/litellm/config.yaml:/etc/litellm/config.yaml:ro"
        "${src}/infra/litellm/start.py:/etc/litellm/start.py:ro"
      ];
    };

    web = {
      image = image "web";
      environment = {
        API_URL = "http://api:8000";
        AGENTS_URL = "http://agents:8084";
        REALTIME_URL = "http://realtime:4000";
        AISOC_DEMO_MODE = "false";
        NODE_ENV = "production";
      };
      ports = [ "127.0.0.1:${toString webPort}:3000" ];
      deps = [
        "api"
        "realtime"
      ];
    };
  };

  containers = lib.mapAttrs' mkContainer services;

  setup = pkgs.writers.writePython3Bin "aisoc-setup" { } (builtins.readFile ./setup.py);
  setupConfig = pkgs.writeText "aisoc-setup.json" (
    builtins.toJSON {
      inherit stack envFile;
      dexSecret = config.age.secrets.dex-aisoc-secret.path;
      required = secretNames;
      templates = lib.mapAttrs (_: svc: svc.secrets) (lib.filterAttrs (_: svc: svc ? secrets) services);
    }
  );
in
{
  options.aisoc = {
    enable = lib.mkEnableOption "AiSOC, LLM triage of the Wazuh alerts";

    ssoDomain = lib.mkOption {
      type = lib.types.str;
      example = "example.com";
      description = ''
        E-mail domain of the Dex users who can log in, as infosec. The
        local admin is admin@aisoc.internal, with AISOC_ADMIN_PASSWORD of
        aisoc.env.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.wazuh-manager.enable;
        message = "aisoc reads the alerts of the local Wazuh indexer: enable wazuh-manager.";
      }
    ];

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
          startUid = 231072;
          count = 65536;
        }
      ];
      subGidRanges = [
        {
          startGid = 231072;
          count = 65536;
        }
      ];
    };

    # Must be at least servicesStartTimeoutMs below.
    systemd.services."home-manager-${user}".serviceConfig.TimeoutStartSec = lib.mkForce "15min";

    home-manager.useGlobalPkgs = true;
    home-manager.useUserPackages = true;
    home-manager.users.${user} = {
      home.stateVersion = "25.05";

      # The first start pulls about 10 GB of images.
      systemd.user.servicesStartTimeoutMs = 900000;

      systemd.user.services.aisoc-setup = {
        Unit = {
          Description = "AiSOC env files";
          # Runs again when a secret changes.
          X-Restart-Triggers = map (f: builtins.hashFile "sha256" f) [
            ../../secrets/aisoc.env.age
            ../../secrets/dex-aisoc-secret.age
          ];
          # A stop would also stop the containers and not start them again.
          X-SwitchMethod = "restart";
        };
        Service = {
          Type = "oneshot";
          RemainAfterExit = true;
          ExecStart = "${setup}/bin/aisoc-setup ${setupConfig}";
        };
        Install.WantedBy = [ "default.target" ];
      };

      services.podman = {
        enable = true;
        # At boot, waiting for the user namespace can take more than the
        # default 15s. If the network unit fails, no container starts.
        networks.${netName}.extraConfig.Service.TimeoutStartSec = 120;
        inherit containers;
      };
    };

    tailnet.vhosts.${domain} = {
      recommendedProxySettings = true;
      # The console gets live updates through websockets.
      proxyWebsockets = true;
      proxyPass = "http://127.0.0.1:${toString webPort}";
    };

    age.secrets = {
      "aisoc.env" = {
        file = ../../secrets/aisoc.env.age;
        owner = user;
        group = user;
      };
      dex-aisoc-secret = {
        file = ../../secrets/dex-aisoc-secret.age;
        owner = user;
        group = user;
      };
    };
  };
}
