# GPU — nixos-26-05 + NVIDIA datacenter userland (./nvidia.nix).
# No dev stack: GPU boxes are compute-first; layer ../nixos-26-05-loaded (or
# your own module) if you want the tooling. Caveat when layering loaded:
# its rootless Docker exports DOCKER_HOST to the per-user socket, which
# shadows the rootful GPU daemon `--gpus all` relies on — disable
# virtualisation.docker.rootless (or at least setSocketVariable) in your
# module.
{ config, lib, ... }:
{
  imports = [
    ../nixos-26-05
    ./nvidia.nix
  ];

  # Normal priority (100) overrides base's mkDefault (1000). Driver version
  # is derived from the actual pin in ./nvidia.nix so the banner
  # can't drift when the dc branch attr moves on a nixpkgs bump.
  machine0.motd.text = import ../nixos-26-05/lib/mkMotd.nix {
    title = "[ m0 ] NixOS ${config.system.nixos.release} · GPU";
    body = [
      "# NVIDIA dc driver ${config.hardware.nvidia.package.version} · CUDA via containers (--gpus all)"
      "$ nvidia-smi"
      ""
      "Built with the #gpu profile, fork to customize:"
      "-> https://github.com/machine0-io/images"
    ];
  };

  # Auto-upgrade tracks this image, not nixos-26-05. Normal priority
  # overrides core/nix.nix's mkDefault. (Same pattern as openclaw/hermes.)
  system.autoUpgrade.flake = "github:machine0-io/images#nixos-26-05-nvidia";

  # core/nix.nix tunes the nix daemon for 1 GB VMs (max-jobs = 1, cores =
  # 1). GPU droplets start at 8 vCPU / 64 GB — let provisions and nightly
  # upgrades use the hardware.
  nix.settings.max-jobs = lib.mkForce "auto";
  nix.settings.cores = lib.mkForce 0;

  # Without this a non-flake `nixos-rebuild` on a GPU VM would rebuild as
  # plain nixos-26-05 and silently drop the NVIDIA stack.
  environment.etc = {
    "nixos/nixos-26-05-nvidia".source = lib.cleanSource ./.;
    "nixos/configuration.nix".text = ''
      { ... }:
      {
        imports = [ /etc/nixos/nixos-26-05-nvidia ];
      }
    '';
  };
}
