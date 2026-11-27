# The Wazuh certificates and the step-ca provisioner that issues them. Used by
# ./default.nix (the certificates) and modules/step-ca (the provisioner).
{
  lib,
  pkgs,
  # Tailscale address of the manager host.
  ip,
}:
rec {
  # The SANs of each certificate. The first one is the subject.
  certNames = {
    indexer = [
      "wazuh.indexer"
      "localhost"
      "127.0.0.1"
      ip
    ];
    admin = [ "wazuh-admin" ];
    # Filebeat client, and wazuh-authd: the agents enroll at this address and
    # check it.
    manager = [
      "wazuh.manager"
      ip
    ];
  };

  # Issues only these names, with O=Wazuh, which no ACME certificate has.
  template = pkgs.writeText "wazuh.tpl" ''
    {{- $allowed := list ${
      lib.concatMapStringsSep " " builtins.toJSON (
        lib.unique (lib.concatLists (lib.attrValues certNames))
      )
    } }}
    {{- range .SANs }}{{ if not (has .Value $allowed) }}{{ fail (printf "wazuh: %s is not allowed" .Value) }}{{ end }}{{ end }}
    {{- if not (has .Subject.CommonName $allowed) }}{{ fail "wazuh: the subject is not allowed" }}{{ end }}
    {
      "subject": {"commonName": {{ toJson .Subject.CommonName }}, "organization": "Wazuh"},
      "sans": {{ toJson .SANs }},
      "keyUsage": ["digitalSignature"],
      "extKeyUsage": ["serverAuth", "clientAuth"]
    }
  '';

  provisioner = {
    type = "JWK";
    name = "wazuh";
    # The private key is secrets/step-ca-wazuh.jwk.age.
    key = lib.importJSON ./step-ca-jwk.json;
    claims = {
      defaultTLSCertDuration = "720h";
      maxTLSCertDuration = "720h";
    };
    options.x509.templateFile = "${template}";
  };
}
