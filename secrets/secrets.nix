let
  # Post-quantum age public key (age1pq1…) of a host or user.
  key = name: builtins.replaceStrings [ "\n" ] [ "" ] (builtins.readFile (./keys + "/${name}.pub"));

  system-strix = key "strix";
  system-garmr = key "garmr";
  system-vapula = key "vapula";
  system-scylla = key "scylla";
  system-fafnir = key "fafnir";
  system-charybdis = key "charybdis";

  gquetel-scylla = key "gquetel-scylla";

  servers = [
    system-strix
    system-garmr
    system-vapula
    system-fafnir
  ];
  workstations = [
    system-scylla
    system-charybdis
  ];
  users = [
    gquetel-scylla
  ];
in
{
  # Recipients of each secret. The content of each file is in README.md.

  # Secrets for strix machine
  "gquetel-strix.age".publicKeys = [ system-strix ] ++ users;
  "thesis-artefacts.age".publicKeys = [ system-strix ] ++ users;
  "gitlab-runner.env.age".publicKeys = [ system-strix ] ++ users;
  "dex-outline-secret.age".publicKeys = [ system-strix ] ++ users;
  "dex-mlflow-secret.age".publicKeys = [ system-strix ] ++ users;
  "mlflow-session-key.age".publicKeys = [ system-strix ] ++ users;
  "plausible-secret-key-base.age".publicKeys = [ system-strix ] ++ users;
  "hermes-outline-password.age".publicKeys = users;
  "restic-strix.pwd.age".publicKeys = [
    system-strix
    system-garmr
  ]
  ++ users;
  "restic-strix.env.age".publicKeys = [ system-strix ] ++ users;

  # Secrets for garmr machine
  "step-ca.pwd.age".publicKeys = [ system-garmr ] ++ users;
  "grafana-secret-key.age".publicKeys = [ system-garmr ] ++ users;
  "plane.env.age".publicKeys = [ system-garmr ] ++ users;
  "wazuh-server.env.age".publicKeys = [ system-garmr ] ++ users;
  "aisoc.env.age".publicKeys = [ system-garmr ] ++ users;
  "step-ca-wazuh.jwk.age".publicKeys = [ system-garmr ] ++ users;
  "dex-aisoc-secret.age".publicKeys = [
    system-strix
    system-garmr
  ]
  ++ users;
  "dex-wazuh-secret.age".publicKeys = [
    system-strix
    system-garmr
  ]
  ++ users;
  "backrest.env.age".publicKeys = [ system-garmr ] ++ users;
  "dex-backrest-secret.age".publicKeys = [
    system-strix
    system-garmr
  ]
  ++ users;
  "backrest-cookie-secret.age".publicKeys = [ system-garmr ] ++ users;

  # Secrets for vapula machine
  "mullvad-pvkey.age".publicKeys = [ system-vapula ] ++ users;
  "dex-hermes-secret.age".publicKeys = [
    system-strix
    system-vapula
  ]
  ++ users;
  "hermes-cookie-secret.age".publicKeys = [ system-vapula ] ++ users;
  "hermes.env.age".publicKeys = [ system-vapula ] ++ users;
  "hermes-plane-token.age".publicKeys = [ system-vapula ] ++ users;
  "hermes-dashboard.env.age".publicKeys = [ system-vapula ] ++ users;
  "agent-secrets.env.age".publicKeys = [ system-vapula ] ++ users;
  "hindsight.env.age".publicKeys = [ system-vapula ] ++ users;
  "hindsight-inference.env.age".publicKeys = [ system-vapula ] ++ users;
  "hindsight-cp.env.age".publicKeys = [ system-vapula ] ++ users;
  "dex-hindsight-secret.age".publicKeys = [ system-strix ] ++ users;
  "hindsight-oauth2-proxy.env.age".publicKeys = [ system-vapula ] ++ users;

  # Secrets for fafnir machine
  "garage.env.age".publicKeys = [ system-fafnir ] ++ users;

  # Secrets for all machines
  "wazuh-authd.pass.age".publicKeys = servers ++ workstations ++ users;
}
