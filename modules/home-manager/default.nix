{
  lib,
  config,
  inputs,
  pkgs,
  ...
}:

with lib;

let
  cfg = config.hm;
  claudeLights = pkgs.callPackage ../../packages/claude-lights { };
in
{
  options.hm = {
    enable = mkEnableOption "Enable home-manager on this machine";
  };

  config = mkIf cfg.enable {
    # use the global pkgs that is configured via the system level nixpkgs options
    home-manager.useGlobalPkgs = true;

    # Claude Code merges these hooks with the hooks in ~/.claude/settings.json,
    # which Hindsight edits at run time.
    environment.etc."claude-code/managed-settings.json".source =
      "${claudeLights}/share/claude-lights/hooks.json";

    # The system build fails if GNOME Shell does not load the extension.
    system.checks = [ (pkgs.testers.runNixOSTest ../../tests/claude-lights.nix) ];

    home-manager.users.gquetel =
      { pkgs, ... }:
      let
        llmAgents = pkgs.callPackage ../../packages/llm-agents {
          inherit inputs;
        };
      in
      {
        home.file =
          let
            addons = pkgs.callPackage ../../packages/zotero-addons/default.nix { };
            extensionsEnv = pkgs.buildEnv {
              name = "zotero-extensions";
              paths = with addons; [
                zotero-better-bibtex
                zotmoov
              ];
            };
          in
          {
            ".zotero/zotero/profiles.ini".text = ''
              [Profile0]
              Name=default
              IsRelative=1
              Path=default
              Default=1

              [General]
              StartWithLastProfile=1
            '';
            ".zotero/zotero/default/extensions" = {
              source = "${extensionsEnv}/share/zotero/extensions/{ec8030f7-c20a-464f-9b0e-13a3a9e97384}";
              recursive = true;
              force = true;
            };
            # Personal Claude Code skill, loaded from ~/.claude/skills.
            ".claude/skills/ponytail".source = "${(import ../../npins).ponytail}/skills/ponytail";
            # Gives /handoff, which moves a session to strix.
            ".claude/skills/handoff".source = ./skills/handoff;
          };

        home.packages =
          with pkgs;
          [
            black
            discord
            drawio
            element-desktop
            gh
            intel-gpu-tools
            nix-init
            nixfmt
            nixpkgs-review
            obsidian
            openvpn
            signal-desktop
            spotify
            tex-fmt # TODO keep ?
            texliveFull
            thunderbird
            tinymist
            treefmt
            typst
            typstyle
            uv
            vlc
            zoom-us
            # Pin zotero because broken: https://github.com/NixOS/nixpkgs/pull/569006
            (import inputs.nixpkgs-zotero { inherit (pkgs.stdenv.hostPlatform) system; }).zotero
          ]
          ++ [
            (pkgs.callPackage "${(import ../../npins).agenix}/pkgs/agenix.nix" { })
            llmAgents."claude-code"
            # Required to have claude code voice mode
            sox
            llmAgents.codex
            nodejs
          ];
        programs.kitty = {
          enable = true;
          # Use names from: https://github.com/kovidgoyal/kitty-themes/tree/master/themes
          # TODO: Have something that looks similar to  vscode theme.
          themeFile = "Seafoam_Pastel";
          keybindings = {
            "ctrl+shift+t" = "new_tab_with_cwd";
            "ctrl+shift+o" = "launch --stdin-source=@last_cmd_output --type=clipboard cat";
          };
        };
        programs.gnome-shell = {
          enable = true;
          extensions = [ { package = claudeLights; } ];
        };

        # https://discourse.nixos.org/t/nixos-options-to-configure-gnome-keyboard-shortcuts/7275/4
        dconf.settings = {
          "org/gnome/settings-daemon/plugins/media-keys" = {
            custom-keybindings = [
              "/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0/"
            ];
          };
          "org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/custom0" = {
            binding = "<Primary><Alt>t";
            command = "kitty";
            name = "open-terminal";
          };
        };

        # Let Home Manager install and manage itself.
        programs.home-manager.enable = true;

        programs.git = {
          enable = true;

          settings = {
            user.name = "gquetel";
            user.email = "quetel.gregor@gmail.com";

            init = {
              defaultBranch = "main";
            };
            pull.rebase = true;
            rebase.autoStash = true;
            # Prevents from using the HTTP version of a repo.
            "url \"github.com:\"".pushInsteadOf = "https://github.com";

            # Display more information about submodules on git status.
            status.submoduleSummary = true;
            diff.submodule = "log";

            # This causes most operations, like git checkout, fetch, pull, push, etc. to automatically recurse into submodules.
            submodule.recurse = true;
          };
        };

        # Diff pager. It highlights the changed words inside a line, which line
        # diffs cannot show for LaTeX paragraphs written on one long line.
        programs.delta = {
          enable = true;
          enableGitIntegration = true;

          options = {
            line-numbers = true;
            navigate = true;
            # A LaTeX paragraph can be more than 1000 characters long. Wrap it
            # fully instead of the default limit of two screen lines.
            wrap-max-lines = "unlimited";
            # Always pair a removed line with the added line that replaces it,
            # so heavily edited paragraphs keep the word-level highlight.
            max-line-distance = "1.0";
          };
        };

        programs.lazygit = {
          enable = true;
          # The binary comes from environment.systemPackages; keep only the config.
          package = null;

          settings.git.diffRenderers = [
            {
              colorArg = "always";
              command = "delta --dark --paging=never";
            }
          ];
        };

        programs.vscode = {
          enable = true;
          # We force declarative extension installation.
          mutableExtensionsDir = false;

          profiles.default = {
            # Disable update notification for extensions.
            enableExtensionUpdateCheck = false;
            extensions =
              with pkgs.vscode-extensions;
              [
                daohong-emilio.yash
                github.vscode-github-actions
                james-yu.latex-workshop
                jnoortheen.nix-ide
                mechatroner.rainbow-csv
                ms-python.black-formatter
                ms-python.python
                ms-python.vscode-pylance
                ms-toolsai.jupyter
                ms-toolsai.jupyter-renderers
                ms-vscode-remote.remote-ssh
                ms-vscode.cpptools
                myriad-dreamin.tinymist
                njpwerner.autodocstring
                redhat.vscode-yaml
                tamasfe.even-better-toml
                ltex-plus.vscode-ltex-plus
                yzhang.markdown-all-in-one
              ]
              ++ pkgs.vscode-utils.extensionsFromVscodeMarketplace ([
                {
                  name = "vscode-edit-csv";
                  publisher = "janisdd";
                  hash = "sha256-Wr3zHz5MfI52YEZHjnB/4Cy+QWl19W8yxoe9eJjbeco=";
                  version = "0.11.8";
                }
                {
                  name = "sand-theme";
                  publisher = "dhrumil";
                  hash = "sha256-6rGOyUtRqjxMBZSG+npOcZnmafIz8uQbyr0+qJW5T34=";
                  version = "0.1.0";
                }
              ]);

            userSettings = {
              "editor.minimap.enabled" = false;
              "black-formatter.args" = [
                "--line-length=85"
              ];
              "editor.rulers" = [
                85
              ];
              "redhat.telemetry.enabled" = false;
              "[typst]" = {
                "editor.wordSeparators" = "`~!@#$%^&*()=+[{]}\\|;:'\",.<>/?";
                "editor.wordWrap" = "bounded";
              };
              "[typst-code]" = {
                "editor.wordSeparators" = "`~!@#$%^&*()=+[{]}\\|;:'\",.<>/?";
              };
              "workbench.colorTheme" = "Sand (Light)";
              "[python]" = {
                "editor.defaultFormatter" = "ms-python.black-formatter";
                "editor.wordWrap" = "off";
                "editor.wordWrapColumn" = 90;
              };
              "notebook.output.textLineLimit" = 90;
              "latex-workshop.latex.autoBuild.run" = "onSave";
              "window.customTitleBarVisibility" = "windowed";
              "github.copilot.enable" = {
                "*" = false;
              };
              "git.openRepositoryInParentFolders" = "never";
              "python.defaultInterpreterPath" = "\${CUSTOM_INTERPRETER_PATH}";
              "latex-workshop.formatting.latex" = "tex-fmt";
              "[csv]" = {
                "editor.wordWrap" = "on";
              };
              "[tex]" = {
                "editor.wordWrap" = "bounded";
              };
              "[latex]" = {
                "editor.wordWrap" = "bounded";
              };
              "terminal.integrated.fontFamily" = "monospace";
              "latex-workshop.latex.outDir" = "%DIR%/output";
              "ltex.language" = "en-GB";
              "ltex.languageToolHttpServerUri" = "http://localhost:8787/";
              "editor.wordWrapColumn" = 90;
              "editor.wordWrap" = "bounded";
              "editor.fontFamily" = "'Hack', 'Droid Sans Mono', 'monospace', monospace";
            };
          };
        };

        # The state version is required and should stay at the version you
        # originally installed.
        home.stateVersion = "25.11";
      };
  };
}
