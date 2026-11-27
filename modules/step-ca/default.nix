{
  config,
  lib,
  pkgs,
  ...
}:
let
  # Refuses names outside *.mesh.gq. The Wazuh indexer gives rights by
  # certificate subject (modules/wazuh-manager), so ACME must never issue a
  # Wazuh name. step-ca reads provisioner policies only from its database,
  # not from ca.json, so the template does the check.
  acmeTemplate = pkgs.writeText "acme.tpl" ''
    {{- range .SANs }}{{ if not (hasSuffix ".mesh.gq" .Value) }}{{ fail (printf "acme: %s is not a *.mesh.gq name" .Value) }}{{ end }}{{ end }}
    {{- if and .Subject.CommonName (not (hasSuffix ".mesh.gq" .Subject.CommonName)) }}{{ fail "acme: the subject is not a *.mesh.gq name" }}{{ end }}
    {
      "subject": {{ toJson .Subject }},
      "sans": {{ toJson .SANs }},
    {{- if typeIs "*rsa.PublicKey" .Insecure.CR.PublicKey }}
      "keyUsage": ["keyEncipherment", "digitalSignature"],
    {{- else }}
      "keyUsage": ["digitalSignature"],
    {{- end }}
      "extKeyUsage": ["serverAuth", "clientAuth"]
    }
  '';
  wazuh = import ../wazuh-manager/step-ca.nix {
    inherit lib pkgs;
    ip = config.machine.meta.ipTailscale;
  };
in
{
  # Some internal (tailnet) web applications cannot use Let's encrypt to generate
  # certificate: we do not own the domains used in the extra records fields.

  # Therefore, we host a private Certificate Authority using step-ca, and generate
  # certificates from there. Traffic will be encrypted on the network, and browsers
  # will be happier.

  # https://smallstep.com/docs/step-ca/

  # 1 - Generate CA certificate:  step certificate create --profile=root-ca \
  #     "garmr Root CA" ca.crt ca.key --no-password --insecure

  # 2 - Generate intermediate certificate with custom password:
  #     step certificate create  --profile=intermediate-ca "garmr Intermediate CA" \
  #     im.crt im.key --ca=../root/ca.crt --ca-key=../root/ca.key

  # 3 - Make sure the user step-ca has access to all files:
  #     chown -R step-ca:step-ca /var/lib/step-ca-data/

  services.step-ca = {
    enable = true;
    # Is required. Address and port of step CA, overrides settings.address.
    # 127.0.0.1 / localhost doesn't work, because these values are used to build URL
    # given at https://ca.mesh.gq/acme/acme/directory.
    address = "100.64.0.5";
    port = 6060;

    # File containing clear-text password for intermediate key passphrase.
    intermediatePasswordFile = config.age.secrets.step-ca-pwd.path;
    settings = {
      root = "/var/lib/step-ca-data/root/ca.crt";
      crt = "/var/lib/step-ca-data/intermediate/im.crt";
      key = "/var/lib/step-ca-data/intermediate/im.key";

      # DNS entries for which the certificate ca.mesh.gq should be valid
      # We add 100.64.0.5, because this is what will be used by links in links
      # provided by https://ca.mesh.gq/acme/acme/directory.

      dnsNames = [
        "ca.mesh.gq"
        "100.64.0.5"
      ];

      db = {
        type = "badgerv2";
        dataSource = "/var/lib/step-ca/db";
        badgerFileLoadingMode = "";
      };
      authority = {
        provisioners = [
          {
            # https://smallstep.com/docs/step-ca/provisioners/#example-3
            # ACME server directory URL is:
            # https://ca.mesh.gq/acme/acme/directory
            type = "ACME";
            name = "acme";
            claims = {
              # Issue certificates that lasts a week rather  than 24h
              defaultTLSCertDuration = "168h";
            };
            options.x509.templateFile = "${acmeTemplate}";
          }
          wazuh.provisioner
        ];

      };
      tls = {
        cipherSuites = [
          "TLS_ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256"
          "TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256"
        ];
        minVersion = 1.2;
        maxVersion = 1.3;
        renegotiation = false;
      };
    };
  };
  # Let a socket bind an address that no interface has yet. step-ca and the
  # ca.mesh.gq vhost listen on 100.64.0.5, which tailscaled adds only once
  # headscale answers, and headscale is served by nginx on this host.
  boot.kernel.sysctl."net.ipv4.ip_nonlocal_bind" = 1;

  # Restart, not stop and start late: in the same switch, wazuh-setup asks it
  # for certificates during the home-manager activation.
  systemd.services.step-ca.stopIfChanged = false;
  security.acme.defaults.renewInterval = "hourly";

  # Certificate for this Vhost will be located under: /var/lib/acme/ca.mesh.gq
  services.nginx.virtualHosts."ca.mesh.gq" = {
    # Enable SSL and use ACME certificate
    forceSSL = true;
    enableACME = true;
    listen = [
      {
        addr = "100.64.0.5";
        port = 443;
        ssl = true;
      }
      {
        addr = "100.64.0.5";
        port = 80;
      }
    ];
    locations."/" = {
      proxyPass = "https://100.64.0.5:6060";
      # Only allow interactions from machines in the tailnet.
      # And localhost for when when tailnet is not active yet.
      extraConfig = ''
        allow 100.64.0.0/10;
        allow fd7a:115c:a1e0::/48;
        allow ::1/128;
        deny all;
      '';
    };
  };

  # Attribute set of certificates to get signed and renewed.
  security.acme.certs."ca.mesh.gq" = {
    # ACME Directory Resource URI: CA API URI.
    server = "https://100.64.0.5:6060/acme/acme/directory";
  };

  environment.systemPackages = with pkgs; [
    step-cli
  ];
}
