{ config, ... }:
let
  dexUrl = "dex.mesh.gq";
  dexPort = 9294;
in
{
  # From: https://wiki.nixos.org/wiki/Outline
  # Maybe: https://github.com/outline/outline/discussions/2089
  # To fix dex failure
  services.dex = {
    enable = true;
    settings = {
      issuer = "https://${dexUrl}";
      storage.type = "sqlite3";
      web.http = "127.0.0.1:${toString dexPort}";
      enablePasswordDB = true;
      staticClients = [
        {
          id = "outline";
          name = "Outline Client";
          redirectURIs = [ "https://notes.mesh.gq/auth/oidc.callback" ];
          secretFile = config.age.secrets.dex-outline-secret.path;
        }
        {
          id = "mlflow";
          name = "MLflow Client";
          redirectURIs = [ "https://mlflow.mesh.gq/callback" ];
          secretFile = config.age.secrets.dex-mlflow-secret.path;
        }
        {
          id = "hermes";
          name = "Hermes Client";
          # Consumed by the oauth2-proxy fronting the Hermes dashboard on vapula.
          redirectURIs = [ "https://hermes.mesh.gq/oauth2/callback" ];
          secretFile = config.age.secrets.dex-hermes-secret.path;
        }
        {
          id = "hindsight";
          name = "Hindsight Client";
          # Consumed by the oauth2-proxy fronting the Hindsight Control Plane on vapula.
          redirectURIs = [ "https://hindsight-ui.mesh.gq/oauth2/callback" ];
          secretFile = config.age.secrets.dex-hindsight-secret.path;
        }
        {
          id = "wazuh";
          name = "Wazuh Client";
          redirectURIs = [ "https://wazuh.mesh.gq/auth/openid/login" ];
          secretFile = config.age.secrets.dex-wazuh-secret.path;
        }
        {
          id = "aisoc";
          name = "AiSOC Client";
          redirectURIs = [ "https://aisoc.mesh.gq/auth/oidc/callback" ];
          secretFile = config.age.secrets.dex-aisoc-secret.path;
        }
        {
          id = "backrest";
          name = "Backrest Client";
          # Consumed by the oauth2-proxy fronting Backrest on garmr.
          redirectURIs = [ "https://backups.mesh.gq/oauth2/callback" ];
          secretFile = config.age.secrets.dex-backrest-secret.path;
        }
      ];
      staticPasswords = [
        {
          email = "gquetel@mail.foo.gq";
          # bcrypt hash of the string "password":  htpasswd -BnC 10 admin | cut -d: -f2
          hash = "$2y$10$bNIVUFkMHUmRGtSEdE9UyOcEM/aiIv7Ru0kdMVTGp.GMUO/y/49wy";
          username = "gquetel";
          # easily generated with `$ uuidgen`
          userID = "8c7742f5-e848-46fc-ac8c-c2b6657eced6";
        }
        {
          # Bot used to push data to mlflow-ingest.mesh.gq
          email = "mlflow-bot@foo.gq";
          hash = "$2y$10$sFZWBEdZyjWbhzFMTvvk.O3mRkDYl4HJoUB.AmfNmjX.W9zgZSvZe";
          username = "mlflow-bot";
          userID = "8aeb94b2-305a-47ac-b509-697af055369e";
        }
        {
          # Hermes agent account for Outline. Password: secrets/hermes-outline-password.age
          email = "hermes@foo.gq";
          hash = "$2b$10$HmBGPWfbTKhTSadzhKKkpe0LeEx1tQTOSHixZumr6shLIyEu8tG1y";
          username = "hermes";
          userID = "0c6ee86f-3b0c-4a79-9db6-4e7503a54722";
        }
      ];
    };
  };

  tailnet.vhosts."dex.mesh.gq".proxyPass = "http://127.0.0.1:${toString dexPort}";

  # Hermes runs on vapula, not strix, so its module (which normally owns this
  # secret) is never imported here to provide it.
  age.secrets.dex-hermes-secret.file = ../../secrets/dex-hermes-secret.age;
  age.secrets.dex-hindsight-secret.file = ../../secrets/dex-hindsight-secret.age;
  age.secrets.dex-wazuh-secret.file = ../../secrets/dex-wazuh-secret.age;
  age.secrets.dex-backrest-secret.file = ../../secrets/dex-backrest-secret.age;
  age.secrets.dex-aisoc-secret.file = ../../secrets/dex-aisoc-secret.age;
}
