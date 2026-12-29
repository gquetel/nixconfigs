# Immich: photo library that the iPhone app backs up to. The originals are on
# the ZFS mirror, and the backup module sends a copy to fafnir every night.
{
  lib,
  config,
  ...
}:
let
  cfg = config.immich;
  media = cfg.mediaLocation;
in
{
  options.immich = {
    enable = lib.mkEnableOption "Immich photo library";

    host = lib.mkOption {
      type = lib.types.str;
      default = "photos.mesh.gq";
      description = "Tailnet-internal hostname serving Immich.";
    };

    mediaLocation = lib.mkOption {
      type = lib.types.str;
      default = "/mmedia/photos";
      description = "Directory of the photos, on its own ZFS dataset.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.immich = {
      enable = true;
      mediaLocation = media;
      # "localhost" makes it listen on [::1] only, which nginx does not use.
      host = "127.0.0.1";
      # The Intel GPU makes the video transcodes.
      accelerationDevices = [ "/dev/dri/renderD128" ];
    };
    users.users.immich.extraGroups = [
      "video"
      "render"
    ];

    # Immich does not create a media directory that is not the default one.
    systemd.tmpfiles.settings.immich-media.${media}.d = {
      user = "immich";
      group = "immich";
      mode = "0700";
    };

    tailnet.vhosts.${cfg.host} = {
      proxyPass = "http://127.0.0.1:${toString config.services.immich.port}";
      proxyWebsockets = true;
      recommendedProxySettings = true;
      # Large videos come from the phone in one request.
      extraConfig = ''
        client_max_body_size 0;
        proxy_request_buffering off;
        proxy_read_timeout 600s;
        proxy_send_timeout 600s;
      '';
    };

    # Immich can make thumbnails and transcodes again, so we only keep the
    # originals and the database.
    backup.paths = [ media ];
    backup.exclude = [
      "${media}/thumbs"
      "${media}/encoded-video"
    ];
    backup.postgresDatabases = [ config.services.immich.database.name ];
  };
}
