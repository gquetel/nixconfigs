# Fails if GNOME Shell does not load the claude-lights extension (OUT OF DATE, ERROR, ...).
{ hostPkgs, ... }:
let
  uuid = (hostPkgs.callPackage ../packages/claude-lights { }).extensionUuid;
in
{
  name = "claude-lights";

  nodes.machine =
    { pkgs, modulesPath, ... }:
    {
      imports = [ "${modulesPath}/../tests/common/user-account.nix" ];
      environment.systemPackages = [ (pkgs.callPackage ../packages/claude-lights { }) ];
      services.xserver.enable = true;
      services.displayManager.gdm.enable = true;
      services.displayManager.autoLogin = {
        enable = true;
        user = "alice";
      };
      services.desktopManager.gnome.enable = true;
    };

  testScript =
    { nodes, ... }:
    let
      user = nodes.machine.users.users.alice;
      uid = toString user.uid;
      run =
        command:
        "su - ${user.name} -c 'DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/${uid}/bus ${command}'";
      info = run "gnome-extensions info ${uuid}";
    in
    ''
      from datetime import timedelta

      machine.wait_for_unit("display-manager.service")
      machine.wait_for_file("/run/user/${uid}/wayland-0")
      machine.wait_for_unit("default.target", "${user.name}")
      machine.wait_until_succeeds("${info}")

      machine.succeed("${run "gnome-extensions enable ${uuid}"}")
      try:
          machine.wait_until_succeeds("${info} | grep -qx '  State: ACTIVE'", timeout=timedelta(seconds=60))
      except Exception:
          print(machine.execute("${info}")[1])
          raise
    '';
}
