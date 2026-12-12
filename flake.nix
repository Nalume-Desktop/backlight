{
  inputs = {
    nalume-dev.url = "github:Nalume-Desktop/nalume-dev";
    nixpkgs.follows = "nalume-dev/nixpkgs";
  };

  outputs = {
    nalume-dev,
    nixpkgs,
    ...
  }: let
    forAllSystems = nixpkgs.lib.genAttrs [
      "aarch64-linux"
      "x86_64-linux"
    ];
  in {
    devShells = forAllSystems (
      system: let
        pkgs = nixpkgs.legacyPackages.${system};
      in {
        default = nalume-dev.lib.${system}.mkDevShell {
          shellHook = ''
            export LD_LIBRARY_PATH="${pkgs.ddcutil}/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
          '';
        };
      }
    );
  };
}
