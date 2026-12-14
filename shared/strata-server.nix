{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.my.strataServer;
  secretsDir = "/var/lib/strata-secrets";
  openWebuiStrataConfig = pkgs.writeShellScript "open-webui-strata-config" ''
    database=/var/lib/open-webui/data/webui.db

    if [ ! -f "$database" ]; then
      exit 0
    fi

    config_table=$(${pkgs.sqlite}/bin/sqlite3 "$database" \
      "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'config';")
    if [ "$config_table" != 1 ]; then
      exit 0
    fi

    updated_at=$(${pkgs.coreutils}/bin/date +%s)
    ${pkgs.sqlite}/bin/sqlite3 "$database" <<SQL
    INSERT INTO config (key, value, updated_at)
      VALUES ('openai.enable', 'true', $updated_at)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at;
    INSERT INTO config (key, value, updated_at)
      VALUES ('openai.api_base_urls', json_array('http://127.0.0.1:${toString cfg.port}/v1'), $updated_at)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at;
    INSERT INTO config (key, value, updated_at)
      VALUES ('openai.api_keys', json_array('$OPENAI_API_KEY'), $updated_at)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at;
    INSERT INTO config (key, value, updated_at)
      VALUES ('ollama.enable', 'false', $updated_at)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at;
    SQL
  '';
in
{
  options.my.strataServer = {
    enable = lib.mkEnableOption "the Strata local AI server role";

    port = lib.mkOption {
      type = lib.types.port;
      default = 8081;
      description = "Host port for Strata's OpenAI-compatible API";
    };
  };

  config = lib.mkIf cfg.enable {
    virtualisation.oci-containers = {
      backend = "docker";

      containers.strata = {
        # GHCR does not publish per-release CUDA tags. Pin the current
        # latest-cuda13 manifest so image updates remain deliberate.
        image = "ghcr.io/niko1221/strata@sha256:a6a07436053436eda13ee8b6905b149ba6e466eb68a8a3180ee4f3238198cb8e";
        autoStart = true;
        volumes = [ "/var/lib/strata:/data" ];
        environmentFiles = [ "${secretsDir}/strata.env" ];
        environment = {
          FAMILY = "qwen4-35b-a3b";
          MODEL = "Compact";
          CONTEXT = "128k";
          PARALLEL = "1";
          KV = "int8";
          VISION = "cpu";
          DRAFTING = "dflash2";
          LOOP = "off";
          GPU = "0";
          TUNE = "quick";
          TUNE_ALLOW_SMALL = "1";
          PORT = toString cfg.port;
          PRESET = "ai-server";
        };
        extraOptions = [
          "--network=host"
          "--device=nvidia.com/gpu=all"
          "--ulimit=memlock=-1:-1"
          "--shm-size=2g"
          "--stop-timeout=120"
        ];
      };
    };

    systemd.tmpfiles.rules = [
      "d /var/lib/strata 0750 root root -"
      "d ${secretsDir} 0700 root root -"
    ];

    # Generate one persistent bearer token outside the Nix store. Strata and
    # Open WebUI receive the same key through separate protected env files.
    systemd.services.strata-environment = {
      description = "Create Strata API authentication environment";
      before = [
        "docker-strata.service"
        "open-webui.service"
      ];
      requiredBy = [
        "docker-strata.service"
        "open-webui.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        UMask = "0077";
      };
      script = ''
        install -d -m 0700 ${secretsDir}

        if [ ! -s ${secretsDir}/api-key ]; then
          ${pkgs.openssl}/bin/openssl rand -hex 24 > ${secretsDir}/api-key.new
          mv ${secretsDir}/api-key.new ${secretsDir}/api-key
        fi

        api_key=$(<${secretsDir}/api-key)
        printf 'API_KEY=%s\n' "$api_key" > ${secretsDir}/strata.env
        printf 'OPENAI_API_KEY=%s\n' "$api_key" > ${secretsDir}/open-webui.env
        chmod 0600 ${secretsDir}/api-key ${secretsDir}/*.env
      '';
    };

    # Wait for the headless GPU and its CDI device definitions before Docker
    # starts Strata. The model data remains persistent across image updates.
    systemd.services.docker-strata = {
      after = [
        "nvidia-persistenced.service"
        "nvidia-container-toolkit-cdi-generator.service"
      ];
      requires = [ "nvidia-persistenced.service" ];
      serviceConfig.ExecStartPre = [
        "+${pkgs.runtimeShell} -c 'for device in /dev/nvidiactl /dev/nvidia0 /dev/nvidia-uvm; do for i in $(seq 1 50); do [ -e $device ] && break; sleep 0.1; done; [ -e $device ] || { echo $device not found; exit 1; }; done'"
      ];
    };

    # Open WebUI persists provider settings in its database, so values from a
    # previous llama.cpp deployment otherwise override the environment. Update
    # only the Strata connection fields while the database is offline.
    systemd.services.open-webui.serviceConfig.ExecStartPre = lib.mkAfter [
      openWebuiStrataConfig
    ];

    # Tailscale clients can use the authenticated Strata endpoint directly.
    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [
      cfg.port
    ];

    services.open-webui = {
      enable = true;
      host = "0.0.0.0";
      port = 8080;
      openFirewall = true;
      environmentFile = "${secretsDir}/open-webui.env";

      environment = {
        ENABLE_OLLAMA_API = "False";
        ENABLE_OPENAI_API = "True";
        OPENAI_API_BASE_URL = "http://127.0.0.1:${toString cfg.port}/v1";
        OPENAI_API_BASE_URLS = "http://127.0.0.1:${toString cfg.port}/v1";
        WEBUI_AUTH = "True";
        ANONYMIZED_TELEMETRY = "False";
        DO_NOT_TRACK = "True";
        SCARF_NO_ANALYTICS = "True";
      };
    };
  };
}
