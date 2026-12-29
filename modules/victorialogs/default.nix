{
  lib,
  config,
  nodes,
  pkgs,
  ...
}:
# VictoriaLogs keeps the journal of all servers in one place. Each server sends
# its journal with systemd-journal-upload (see modules/servers), and Grafana
# reads the logs through the VictoriaLogs data source.
let
  cfg = config.victorialogs;
  ip = config.machine.meta.ipTailscale;

  # The Tailscale addresses of the hosts that send their journal. Only they
  # can connect.
  senders = lib.mapAttrsToList (_: node: node.config.machine.meta.ipTailscale) (
    lib.filterAttrs (_: node: node.config.services.journald.upload.enable) nodes
  );
in
{
  options.victorialogs = with lib; {
    enable = mkEnableOption "VictoriaLogs, the log store of the fleet";

    port = mkOption {
      type = types.port;
      default = 9428;
      description = "Port that VictoriaLogs listens on, at the Tailscale address.";
    };
  };

  config = lib.mkIf cfg.enable {
    services.victorialogs = {
      enable = true;
      listenAddress = "${ip}:${toString cfg.port}";
      extraOptions = [
        "-retentionPeriod=30d"
        # We keep 10% of the disk free for the other services of this host.
        "-retention.maxDiskUsagePercent=90"
      ];
    };

    # We listen on the Tailscale address, so we wait until it is available.
    systemd.services.victorialogs = {
      after = [ "tailscale-wait-online.service" ];
      requires = [ "tailscale-wait-online.service" ];
    };

    # tailscaled accepts all tailscale0 traffic before nixos-fw, so we filter
    # in the raw table. The logs can contain private data: only the hosts of
    # the fleet can connect.
    networking.firewall.extraCommands = ''
      for ipt in iptables ip6tables; do
        $ipt -t raw -D PREROUTING -i tailscale0 -p tcp --dport ${toString cfg.port} -j victorialogs-in 2>/dev/null || true
        $ipt -t raw -F victorialogs-in 2>/dev/null || $ipt -t raw -N victorialogs-in
      done
      ${lib.concatMapStrings (src: ''
        iptables -t raw -A victorialogs-in -s ${src} -j RETURN
      '') senders}
      for ipt in iptables ip6tables; do
        $ipt -t raw -A victorialogs-in -j DROP
        $ipt -t raw -A PREROUTING -i tailscale0 -p tcp --dport ${toString cfg.port} -j victorialogs-in
      done
    '';

    # We do not use services.grafana.declarativePlugins: it replaces the plugin
    # directory, and Grafana then does not find its own core plugins
    # (prometheus, loki...), which it keeps there. We add a link instead.
    systemd.tmpfiles.settings.grafana-victorialogs = lib.mkIf config.grafana.enable {
      "${config.services.grafana.dataDir}/plugins/victoriametrics-logs-datasource"."L+".argument =
        "${pkgs.grafanaPlugins.victoriametrics-logs-datasource}";
    };
    systemd.services.grafana.restartTriggers = lib.mkIf config.grafana.enable [
      pkgs.grafanaPlugins.victoriametrics-logs-datasource
    ];

    services.grafana = lib.mkIf config.grafana.enable {
      provision = {
        enable = true;
        datasources.settings.datasources = [
          {
            name = "VictoriaLogs";
            type = "victoriametrics-logs-datasource";
            access = "proxy";
            url = "http://${ip}:${toString cfg.port}";
          }
        ];
      };
    };
  };
}
