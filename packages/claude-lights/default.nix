# GNOME Shell extension and Claude Code hook: one top bar light per Claude Code session.
# We set shell-version to the GNOME Shell we build against; tests/claude-lights.nix
# checks that this GNOME Shell loads it.
{
  pkgs,
  lib,
  jq,
}:
(pkgs.callPackage "${(import ../../npins).claude-lights}" { }).overrideAttrs (old: {
  nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ jq ];
  postInstall = ''
    m=$out/share/gnome-shell/extensions/${old.passthru.extensionUuid}/metadata.json
    jq '."shell-version" = ["${lib.versions.major pkgs.gnome-shell.version}"]' $m > $m.tmp
    mv $m.tmp $m
  '';
})
