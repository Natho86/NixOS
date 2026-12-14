{ pkgs, ... }:

{
  # The current nixpkgs cargo setup hook forces aws-lc-sys to find a system
  # AWS-LC installation, but these packages only have OpenSSL available. Use
  # the crates' vendored AWS-LC source until the nixpkgs regression is fixed.
  nixpkgs.overlays = [
    (final: prev: {
      codex = prev.codex.overrideAttrs (old: {
        env = (old.env or { }) // {
          AWS_LC_SYS_USE_SYSTEM = "0";
        };
        buildInputs = (old.buildInputs or [ ]) ++ [
          prev.zstd
          prev.oniguruma
          prev.sqlite
        ];
        preBuild = (old.preBuild or "") + ''
          export AWS_LC_SYS_USE_SYSTEM=0
        '';
      });

      pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
        (pythonFinal: pythonPrev: {
          chromadb = pythonPrev.chromadb.overrideAttrs (old: {
            nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [
              prev.pkg-config
            ];
            buildInputs = (old.buildInputs or [ ]) ++ [
              prev.jemalloc
              prev.sqlite
            ];
            preBuild = (old.preBuild or "") + ''
              export JEMALLOC_OVERRIDE=${prev.jemalloc}/lib/libjemalloc.so
            '';
          });

          primp = pythonPrev.primp.overrideAttrs (old: {
            env = (old.env or { }) // {
              AWS_LC_SYS_USE_SYSTEM = "0";
            };
            nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [
              prev.pkg-config
            ];
            buildInputs = (old.buildInputs or [ ]) ++ [
              prev.zstd
              prev.oniguruma
              prev.sqlite
              prev.zlib
            ];
            preBuild = (old.preBuild or "") + ''
              export AWS_LC_SYS_USE_SYSTEM=0
            '';
          });
        })
      ];
    })
  ];
}
