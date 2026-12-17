# Hermes — nixos-26-05-loaded + the Hermes Agent CLI from NousResearch/hermes-agent.
#
# Installs the `hermes` CLI. MOTD points the user at `hermes setup`
# (interactive wizard) and the messaging-gateway flow. We do not
# pre-enable services.hermes-agent — the wizard is what wires API keys
# and platform tokens, and it should remain user-driven.
{
  config,
  pkgs,
  lib,
  inputs,
  ...
}:
let
  inherit (pkgs.stdenv.hostPlatform) system;
  hermesPkg = inputs.hermes-agent.packages.${system}.default;
in
{
  imports = [
    ../nixos-26-05-loaded
    ../nixos-26-05-loaded/development/playwright-mcp.nix
    inputs.hermes-agent.nixosModules.default
  ];

  environment.systemPackages = [ hermesPkg ];

  # mkForce (50) overrides nixos-26-05-loaded's normal priority (100).
  machine0.motd.text = lib.mkForce (
    import ../nixos-26-05/lib/mkMotd.nix {
      title = "[ m0 ] NixOS ${config.system.nixos.release} · Hermes Agent ☤";
      body = [
        "# Quick start:"
        "$ hermes setup"
        "$ hermes"
        ""
        "# Messaging gateway (Telegram / Discord / Slack / ...):"
        "$ hermes gateway setup"
        "$ hermes gateway start"
        ""
        "Built with the #hermes profile, fork to customize:"
        "-> https://github.com/machine0-io/images"
      ];
    }
  );

  # Auto-upgrade tracks this image, not nixos-26-05-loaded. Normal priority
  # overrides the one that nixos-26-05-loaded sets.
  system.autoUpgrade.flake = "github:machine0-io/images#nixos-26-05-hermes";
}
