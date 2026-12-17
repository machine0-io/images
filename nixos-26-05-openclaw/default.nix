# OpenClaw — nixos-26-05-loaded + the OpenClaw CLI from nix-openclaw.
#
# Installs the `openclaw` CLI and tells the user, via MOTD, to run
# `openclaw onboard --install-daemon` to start the interactive onboarding.
# We do not pre-enable services.openclaw-gateway — onboarding is what wires
# secrets/identity, and it should remain user-driven.
{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
let
  inherit (pkgs.stdenv.hostPlatform) system;
  openclawPkg = inputs.nix-openclaw.packages.${system}.openclaw;
in
{
  imports = [
    ../nixos-26-05-loaded
    ../nixos-26-05-loaded/development/playwright-mcp.nix
  ];

  environment.systemPackages = [ openclawPkg ];

  # mkForce (50) overrides nixos-26-05-loaded's normal priority (100).
  machine0.motd.text = lib.mkForce (
    import ../nixos-26-05/lib/mkMotd.nix {
      title = "[ m0 ] NixOS ${config.system.nixos.release} · OpenClaw 🦞";
      body = [
        "# Start onboarding (~60s on first run):"
        "$ openclaw onboard --install-daemon"
        ""
        "Built with the #openclaw profile, fork to customize:"
        "-> https://github.com/machine0-io/images"
      ];
    }
  );

  # Auto-upgrade tracks this image, not nixos-26-05-loaded. Normal priority
  # overrides the one that nixos-26-05-loaded sets.
  system.autoUpgrade.flake = "github:machine0-io/images#nixos-26-05-openclaw";
}
