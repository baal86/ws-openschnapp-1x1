{
  nixConfig = {
    extra-substituters = [
      "https://nix-cache.fossi-foundation.org"
    ];
    extra-trusted-public-keys = [
      "nix-cache.fossi-foundation.org:3+K59iFwXqKsL7BNu6Guy0v+uTlwsxYQxjspXzqLYQs="
    ];
  };

  inputs = {
    librelane.url = "github:librelane/librelane/dev";
  };

  outputs =
    {
      self,
      librelane,
      ...
    }:
    let
      nix-eda = librelane.inputs.nix-eda;
      devshell = librelane.inputs.devshell;
      nixpkgs = nix-eda.inputs.nixpkgs;
      lib = nixpkgs.lib;
    in
    {
      # Outputs
      legacyPackages = nix-eda.forAllSystems (
        system:
        import nixpkgs {
          inherit system;
          overlays = [
            nix-eda.overlays.default
            devshell.overlays.default
            librelane.overlays.default
            (final: prev: {
              verilator = prev.verilator.overrideAttrs (old: {
                patches = (old.patches or []) ++ [
                  ./verilator-real-vpi.patch
                ];
              });
            })
          ];
        }
      );

      packages = nix-eda.forAllSystems (system: {
        inherit (self.legacyPackages.${system}.python3.pkgs) ;
      });

      devShells = nix-eda.forAllSystems (
        system:
        let
          pkgs = (self.legacyPackages.${system});
          callPackage = lib.callPackageWith pkgs;
        in
        {
          default = pkgs.librelane-shell.override ({
            extra-env = [
              {
                name = "PDK_ROOT";
                eval = ''"$(git rev-parse --show-toplevel)/gf180mcu"'';
              }
              {
                name = "CXX";
                value = "${pkgs.stdenv.cc}/bin/c++";
              }
              {
                name = "CPATH";
                value = "${pkgs.lz4.dev}/include:${pkgs.zlib.dev}/include";
              }
              {
                name = "LIBRARY_PATH";
                value = "${pkgs.lib.getLib pkgs.lz4}/lib:${pkgs.lib.getLib pkgs.zlib}/lib";
              }
            ];

            extra-packages = with pkgs; [
              # Utilities
              gnumake
              gnugrep
              gawk
              yq-go

              # Simulation
              stdenv.cc
              iverilog
              verilator

              # Waveform viewing
              gtkwave
              surfer
            ];

            extra-python-packages =
              ps: with ps; [
                # For logo generation
                pillow

              ] ++ lib.optionals (ps ? cocotb) [
                # Verification
                # (cocotb is only supported on some platforms due to ghdl-bin:
                # https://github.com/fossi-foundation/nix-eda/blob/main/nix/ghdl-bin.toml)
                cocotb
              ];
          });
        }
      );
    };
}
