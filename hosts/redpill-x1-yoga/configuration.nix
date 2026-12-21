# Host-specific configuration for redpill-x1-yoga
{
  config,
  lib,
  pkgs,
  ...
}:

let
  hackermanTheme = pkgs.runCommand "plymouth-theme-hackerman" { } ''
    theme_dir="$out/share/plymouth/themes/hackerman"
    mkdir -p "$theme_dir"
    cp -r ${pkgs.plymouth}/share/plymouth/themes/script/. "$theme_dir/"
    cp "$theme_dir/script.script" "$theme_dir/hackerman.script"
    cp ${pkgs.writeText "hackerman.plymouth" "[Plymouth Theme]\nName=Hackerman\nDescription=Minimal green terminal boot theme\nModuleName=script\n\n[script]\nImageDir=@THEME_DIR@\nScriptFile=@THEME_DIR@/hackerman.script\nConsoleLogBackgroundColor=0x020604\n"} "$theme_dir/hackerman.plymouth"
    substituteInPlace "$theme_dir/hackerman.plymouth" \
      --replace-fail @THEME_DIR@ "$theme_dir"
    substituteInPlace "$theme_dir/hackerman.script" \
      --replace-fail \
        'Window.SetBackgroundTopColor(0.234, 0.43, 0.705);' \
        'Window.SetBackgroundTopColor(0.015, 0.055, 0.03);' \
      --replace-fail \
        'Window.SetBackgroundBottomColor(0.16, 0.25, 0.44);' \
        'Window.SetBackgroundBottomColor(0.002, 0.008, 0.004);'
  '';

  strataUrl = "http://ai-server.taildbe21.ts.net:8081";
  strataModel = "qwen4-35b-a3b-compact";
  strataSelection = "strata/${strataModel}";
  strataContext = 131072;
  strataOutput = 8192;
  omp = pkgs.stdenvNoCC.mkDerivation rec {
    pname = "oh-my-pi";
    version = "19.7.0";
    src = pkgs.fetchurl {
      url = "https://github.com/can1357/oh-my-pi/releases/download/v${version}/omp-linux-x64";
      hash = "sha256-EFmJWDIR3dsTqcVsDmcfOA4z8Vq39+SgQlDn6qRBohY=";
    };
    dontUnpack = true;
    dontStrip = true;
    nativeBuildInputs = [ pkgs.autoPatchelfHook ];
    buildInputs = [ pkgs.stdenv.cc.cc.lib ];
    installPhase = ''
      runHook preInstall
      install -Dm755 "$src" "$out/bin/omp"
      runHook postInstall
    '';
  };

  strataProvider = {
    baseUrl = "${strataUrl}/v1";
    api = "openai-completions";
    models = [
      {
        id = strataModel;
        contextWindow = strataContext;
        maxTokens = strataOutput;
      }
    ];
  };

  strataOpenCode = pkgs.writeText "opencode-strata.json" (
    builtins.toJSON {
      model = strataSelection;
      small_model = strataSelection;
      providers.strata = {
        name = "Strata";
        package = "@opencode/ai/providers/openai-compatible";
        settings = {
          baseURL = "${strataUrl}/v1";
          apiKey = "{env:STRATA_API_KEY}";
        };
        models.${strataModel} = {
          name = strataModel;
          limit = {
            context = strataContext;
            output = strataOutput;
          };
        };
      };
    }
  );

  strataCommand =
    name: command: setup: args:
    lib.hiPrio (
      pkgs.writeShellScriptBin name ''
        case "''${1-}" in
          --version|-V|--help|-h) exec ${command} "$@" ;;
        esac

        key_file="''${XDG_CONFIG_HOME:-$HOME/.config}/strata/api-key"
        if [[ -z "''${STRATA_API_KEY:-}" && -r "$key_file" ]]; then
          STRATA_API_KEY="$(< "$key_file")"
        fi
        if [[ -z "''${STRATA_API_KEY:-}" ]]; then
          printf 'Strata requires STRATA_API_KEY or a key in %s\n' "$key_file" >&2
          exit 1
        fi
        export STRATA_API_KEY
        ${setup}
        exec ${command} ${lib.escapeShellArgs args} "$@"
      ''
    );
in
{
  # Import hardware configuration
  imports = [ ./hardware-configuration.nix ];

  # A quiet, terminal-like Plymouth screen for the encrypted-disk prompt.
  # The theme reuses Plymouth's maintained script assets and only changes the
  # colours/name, so the password dialog remains compatible with the initrd.
  boot.plymouth = {
    enable = true;
    theme = "hackerman";
    themePackages = [ hackermanTheme ];
  };
  boot.kernelParams = [
    "quiet"
    "splash"
  ];

  # Hostname
  networking.hostName = "redpill-x1-yoga";

  # Keep GNOME and Plasma available alongside the curated Hyprland session.
  # GNOME follows nixpkgs-unstable because this flake tracks that channel.
  services.desktopManager.gnome.enable = true;
  services.desktopManager.plasma6.enable = true;

  home-manager.users.nath = {
    xdg.configFile."gnome-mimeapps.list".text = ''
      [Default Applications]
      text/plain=org.gnome.TextEditor.desktop;
    '';

    home.packages = [
      pkgs.powershell
      (strataCommand "claude" "${pkgs.claude-code}/bin/claude"
        ''
          unset ANTHROPIC_API_KEY
          export ANTHROPIC_AUTH_TOKEN="$STRATA_API_KEY"
          export ANTHROPIC_BASE_URL=${lib.escapeShellArg strataUrl}
          export ANTHROPIC_DEFAULT_HAIKU_MODEL=${lib.escapeShellArg strataModel}
          export ANTHROPIC_DEFAULT_SONNET_MODEL=${lib.escapeShellArg strataModel}
          export ANTHROPIC_DEFAULT_OPUS_MODEL=${lib.escapeShellArg strataModel}
          export CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1
          export CLAUDE_CODE_MAX_CONTEXT_TOKENS=${toString strataContext}
          export CLAUDE_CODE_MAX_OUTPUT_TOKENS=${toString strataOutput}
        ''
        [
          "--model"
          strataModel
        ]
      )
      (strataCommand "codex-strata" "${pkgs.codex}/bin/codex" "" [
        "-c"
        "model_provider=\"strata\""
        "-c"
        "model=\"${strataModel}\""
        "-c"
        "model_context_window=${toString strataContext}"
        "-c"
        "model_reasoning_effort=\"none\""
        "-c"
        "model_providers.strata.name=\"Strata\""
        "-c"
        "model_providers.strata.base_url=\"${strataUrl}/v1\""
        "-c"
        "model_providers.strata.env_key=\"STRATA_API_KEY\""
        "-c"
        "model_providers.strata.wire_api=\"responses\""
      ])
      (strataCommand "pi" "${pkgs.pi-coding-agent}/bin/pi"
        ''
          case "''${1-}" in
            install|remove|uninstall|update|list|config|auth|mcp)
              exec ${pkgs.pi-coding-agent}/bin/pi "$@" ;;
          esac
        ''
        [
          "--provider"
          "strata"
          "--model"
          strataModel
        ]
      )
      (strataCommand "opencode" "${pkgs.opencode}/bin/opencode" ''
        export OPENCODE_CONFIG=${lib.escapeShellArg (toString strataOpenCode)}
      '' [ ])
      (strataCommand "omp" "${omp}/bin/omp" "" [
        "--model"
        strataSelection
      ])
    ];

    home.file.".pi/agent/models.json".text = builtins.toJSON {
      providers.strata = strataProvider // {
        apiKey = "$STRATA_API_KEY";
      };
    };
    # JSON is valid YAML and keeps the model definition shared with Pi.
    home.file.".omp/agent/models.yml".text = builtins.toJSON {
      providers.strata = strataProvider // {
        apiKey = "STRATA_API_KEY";
      };
    };
  };

  # GNOME's lock screen expects the display-manager session registration that
  # GDM provides. ReGreet/greetd can launch GNOME, but the resulting session
  # cannot service GNOME Shell's lock request (Super+L and loginctl both fail).
  # GDM still discovers the GNOME, Plasma, and Hyprland session entries.
  services.displayManager.gdm.enable = true;
  services.displayManager.regreet.enable = lib.mkForce false;
  services.greetd.enable = lib.mkForce false;
  services.displayManager.defaultSession = "gnome";
  services.displayManager.autoLogin = {
    enable = true;
    user = "nath";
  };

  # Keep the existing ReGreet styling available if the host is later switched
  # back to greetd, without enabling ReGreet alongside GDM.
  services.displayManager.regreet = {
    theme.name = "Adwaita-dark";
    iconTheme.name = "Adwaita";
    extraCss = ''
      window {
        background: linear-gradient(135deg, #171a21 0%, #242938 100%);
      }

      # Keep the login card readable without making the background feel heavy.
      box#login {
        background: alpha(#111318, 0.82);
        border: 1px solid alpha(#ffffff, 0.10);
        border-radius: 18px;
        padding: 28px;
      }

      button, entry, dropdown {
        border-radius: 10px;
      }

      button.suggested-action {
        min-height: 42px;
      }
    '';
  };

  # Keep WireGuard available but disabled by default; toggle to true when needed.
  my.wireguard.enable = lib.mkDefault false;

  # sops-nix age key location for this host. Overrides shared/configuration.nix's
  # default of /home/nath/.config/sops/age/keys.txt: sops-nix's activation script
  # (system.activationScripts.setupSecrets) runs during early boot, before /home
  # is mounted, so a key under /home can never be read there and secrets silently
  # fail to render (see: /run/secrets/rendered/* never created, breaking the
  # Documents CIFS mount). /etc is on the root filesystem and available at that
  # point in boot.
  #
  # ACTION REQUIRED before rebuilding: copy the existing key to the new path,
  # e.g. `sudo install -D -m 0400 /home/nath/.config/sops/age/keys.txt /etc/sops/age/keys.txt`
  sops.age.keyFile = lib.mkForce "/etc/sops/age/keys.txt";

  # LUKS encryption setup for this machine
  boot.initrd.luks.devices."cryptroot" = {
    device = "/dev/disk/by-uuid/1fe239ed-81f2-4c97-80cc-30c24ffe8e2f"; # Laptop LUKS UUID
    allowDiscards = true; # Improves SSD performance
  };

  # ReGreet is configured above and appears after disk unlock and whenever a
  # desktop session exits, so all installed sessions remain selectable.

  # Power management for laptop (TLP)
  services.power-profiles-daemon.enable = false; # Conflicts with TLP
  services.tlp = {
    enable = true;
    settings = {
      CPU_SCALING_GOVERNOR_ON_AC = "performance";
      CPU_SCALING_GOVERNOR_ON_BAT = "powersave";

      CPU_ENERGY_PERF_POLICY_ON_AC = "performance";
      CPU_ENERGY_PERF_POLICY_ON_BAT = "power";

      START_CHARGE_THRESH_BAT0 = 40;
      STOP_CHARGE_THRESH_BAT0 = 80;
    };
  };
  # Passwordless sudo for nixos-rebuild only (not blanket sudo). Scoped to
  # the stable /run/current-system/sw/bin symlink, not a content-addressed
  # /nix/store path, so it keeps working across rebuilds. Anything run as
  # user nath can now switch/rollback the system without a password prompt
  # to notice or stop it -- accepted trade-off for rebuild convenience on
  # this personal laptop.
  security.sudo.extraRules = [
    {
      users = [ "nath" ];
      commands = [
        {
          command = "/run/current-system/sw/bin/nixos-rebuild";
          options = [ "NOPASSWD" ];
        }
      ];
    }
  ];

  # SSH server configuration
  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = true; # Set to false after setting up SSH keys
      X11Forwarding = false;
    };
  };

}
