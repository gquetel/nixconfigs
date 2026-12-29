{ config, pkgs, ... }:
{

  # ----------------- mediaserver user & group -----------------
  users.groups.mediaserver = { };

  users.users.mediaserver = {
    isNormalUser = true;
    group = "mediaserver";
  };

  # ----------------- Services -----------------
  services.sonarr = {
    enable = true;
    user = "mediaserver";
    group = "mediaserver";
  };

  services.radarr = {
    enable = true;
    user = "mediaserver";
    group = "mediaserver";
  };

  services.jellyfin = {
    enable = true;
    user = "mediaserver";
    group = "mediaserver";
  };

  services.jackett = {
    enable = true;
    user = "mediaserver";
    group = "mediaserver";
  };

  services.deluge = {
    enable = true;
    authFile = "/home/mediaserver/.deluge-info";
    user = "mediaserver";
    group = "mediaserver";
    declarative = true;
    openFirewall = false;
    web.enable = true;
    config = {
      download_location = "/mmedia/deluge/";
      enabled_plugins = [ "Label" ];
      allow_remote = true;
      max_active_seeding = 200;
      max_active_downloading = 10;
      max_active_limit = 200;
      listen_ports = [
        56881
        56881
      ];
    };
  };

  systemd.services.deluged = config.mullvad.confine;
  mullvad.proxies.deluge-rpc = {
    listen = "127.0.0.1:58846";
    connect = "127.0.0.1:58846";
  };

  services.seerr = {
    enable = true;
    port = 8097;
  };

  services.audiobookshelf = {
    enable = true;
    user = "mediaserver";
    group = "mediaserver";
  };
  # Public service: it can write only its state and the audiobook libraries.
  systemd.services.audiobookshelf.serviceConfig = {
    ProtectSystem = "strict";
    ProtectHome = true;
    ReadWritePaths = [
      "/mmedia/books"
      "/mmedia/books-fr"
    ];
    PrivateTmp = true;
    NoNewPrivileges = true;
  };

  # Indexer manager for ReadMeABook. Its indexers are the Jackett feeds.
  services.prowlarr = {
    enable = true;
    # TEMPORARY: prowlarr 3.2.1 on nixos-26.11 needs a newer .NET SDK that is
    # only on release-26.11 (NixOS/nixpkgs#603818). We take it from there
    # until the channel has it, then we remove this.
    package =
      (import (fetchTarball {
        url = "https://github.com/NixOS/nixpkgs/archive/2b3e32f383b898dd2d63f0133062d3f176925674.tar.gz";
        sha256 = "01vk6bbz23c360lflr50vjyx7j0phlmzid2h3jmp3l770wpxspq1";
      }) { inherit (pkgs.stdenv.hostPlatform) system; }).prowlarr;
    settings.server.bindaddress = "127.0.0.1";
  };

  # ReadMeABook finds and downloads audiobooks. We run one instance for each
  # language, and each instance keeps its own data and its own library folder.
  users.users.mediaserver.linger = true;
  virtualisation.podman.enable = true;
  systemd.tmpfiles.settings.lismoiunlivre."/mmedia/books-fr".d = {
    user = "mediaserver";
    group = "mediaserver";
    mode = "0755";
  };
  home-manager.users.mediaserver = {
    home.stateVersion = "26.11";
    services.podman =
      let
        readmeabook = name: port: library: {
          # Re-resolve with
          # `skopeo inspect --format '{{.Digest}}' docker://<ref>` when bumping.
          image = "ghcr.io/kikootwo/readmeabook:1.4.0@sha256:0a25c054677cd3c72961ccec4aa3b030387ebea99c32b439ca9739c2780f5409";
          # 169.254.1.2 is the host loopback: Prowlarr and Deluge listen there.
          network = "pasta:--map-host-loopback,169.254.1.2";
          ports = [ "127.0.0.1:${toString port}:3030" ];
          environment = {
            PUID = "0";
            PGID = "0";
          };
          # Same paths as on the host, so Deluge's download paths match.
          volumes = [
            "${name}-config:/app/config"
            "${name}-cache:/app/cache"
            "${name}-pgdata:/var/lib/postgresql/data"
            "${name}-redis:/var/lib/redis"
            "/mmedia/deluge:/mmedia/deluge"
            "${library}:${library}"
          ];
          extraPodmanArgs = [ "--security-opt=no-new-privileges" ];
        };
      in
      {
        enable = true;
        containers.readmeabook = readmeabook "readmeabook" 3030 "/mmedia/books";
        containers.lismoiunlivre = readmeabook "lismoiunlivre" 3031 "/mmedia/books-fr";
      };
  };

  # ----------------- Nginx reverse proxy -----------------
  # Don't forget to add 127.0.0.1 to known proxies in Jellyfin's config
  # see https://jellyfin.org/docs/general/post-install/networking/reverse-proxy/.
  services.nginx.virtualHosts."movies.gquetel.fr" = {
    forceSSL = true;
    enableACME = true;
    locations."/" = {
      proxyPass = "http://127.0.0.1:8096";
      proxyWebsockets = true;
    };
    listen = [
      {
        addr = "[::]";
        port = 444;
        ssl = true;
        proxyProtocol = true;
      }
      {
        addr = "0.0.0.0";
        port = 80;
      }
    ];
  };

  services.nginx.virtualHosts."dmd.gquetel.fr" = {
    forceSSL = true;
    enableACME = true;
    locations."/" = {
      proxyPass = "http://127.0.0.1:8097";
    };
    listen = [
      {
        addr = "[::]";
        port = 444;
        ssl = true;
        proxyProtocol = true;
      }
      # Allows ACME requests in.
      {
        addr = "[::]";
        port = 80;
      }
      {
        addr = "0.0.0.0";
        port = 80;
      }
    ];
  };

  services.nginx.virtualHosts."audio.gquetel.fr" = {
    forceSSL = true;
    enableACME = true;
    locations."/" = {
      proxyPass = "http://127.0.0.1:${toString config.services.audiobookshelf.port}";
      proxyWebsockets = true;
      # Allows audiobook uploads from the web UI. Without buffering,
      # Audiobookshelf rejects an unauthenticated upload before nginx stores it.
      extraConfig = ''
        client_max_body_size 0;
        proxy_request_buffering off;
      '';
    };
    listen = [
      {
        addr = "[::]";
        port = 444;
        ssl = true;
        proxyProtocol = true;
      }
      # Allows ACME requests in.
      {
        addr = "[::]";
        port = 80;
      }
      {
        addr = "0.0.0.0";
        port = 80;
      }
    ];
  };

  tailnet.vhosts = {
    "deluge.mesh.gq".proxyPass = "http://127.0.0.1:8112";
    "veste.mesh.gq".proxyPass = "http://127.0.0.1:9117";
    "sonarr.mesh.gq".proxyPass = "http://127.0.0.1:8989";
    "radarr.mesh.gq".proxyPass = "http://127.0.0.1:7878";
    "prowlarr.mesh.gq".proxyPass = "http://127.0.0.1:9696";
    "readmeabook.mesh.gq".proxyPass = "http://127.0.0.1:3030";
    "lismoiunlivre.mesh.gq".proxyPass = "http://127.0.0.1:3031";
  };

  # ----------------- Other -----------------
  # fail2ban rules for too many authentication attempts.
  environment.etc = {
    "fail2ban/filter.d/jellyfin.conf".text = ''
      [Definition]
            failregex = ^.*Authentication request for .* has been denied \(IP: "?<ADDR>"?\)\.'';

    "fail2ban/jail.d/jellyfin.local".text = ''
      [jellyfin]
            backend = auto
            enabled = true
            port = 80,443
            protocol = tcp
            filter = jellyfin
            maxretry = 5
            bantime = 36000
            findtime = 3600
            logpath = /var/lib/jellyfin/log/log_*'';
  };

}
