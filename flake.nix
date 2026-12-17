{
  description = "machine0 NixOS images";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Both pin nixos-unstable upstream; they deliberately do NOT follow our
    # 26.05 nixpkgs, to avoid eval breakage.
    nix-openclaw.url = "github:openclaw/nix-openclaw";
    hermes-agent.url = "github:NousResearch/hermes-agent";
  };

  outputs =
    inputs@{ nixpkgs, ... }:
    let
      system = "x86_64-linux";

      # One output per image directory, under the name of the directory. Each
      # directory imports the one it is layered on.
      images = nixpkgs.lib.genAttrs [
        "nixos-26-05"
        "nixos-26-05-loaded"
        "nixos-26-05-hermes"
        "nixos-26-05-openclaw"
        "nixos-26-05-nvidia"
      ] (name: ./. + "/${name}");

      mkSystem =
        modules:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = {
            inherit inputs;
            nixpkgsUnstable = inputs.nixpkgs-unstable;
            homeManager = inputs.home-manager;
          };
          modules = modules ++ [ { system.stateVersion = "26.05"; } ];
        };
    in
    {
      # `nixos-rebuild switch --flake ..#<directory>` on a machine.
      nixosConfigurations = builtins.mapAttrs (_: directory: mkSystem [ directory ]) images;

      # `nix build ..#<directory>` writes result/<name>.qcow2.gz.
      packages.${system} = builtins.mapAttrs (
        _: directory:
        (mkSystem [
          directory
          ./nixos-26-05/image.nix
        ]).config.system.build.machine0Image
      ) images;
    };
}
