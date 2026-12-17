# Loaded — nixos-26-05 + dev stack. Build tools, language runtimes,
# AI agents, rootless Docker, npm, clone-repos-on-init,
# install-skills-on-init, and a Home Manager-driven shell (zsh + starship +
# zoxide + eza + screen) for the `nix` user.
{
  config,
  pkgs,
  lib,
  nixpkgsUnstable,
  ...
}:
let
  overlays = import ./overlays.nix { inherit nixpkgsUnstable; };
in
{
  imports = [
    ../nixos-26-05
    ./development/packages.nix
    ./development/services.nix
    ./development/clone-repos.nix
    ./development/install-skills.nix
    ./home
  ];

  machine0.profile.loaded = true;

  # Auto-upgrade tracks this image, not nixos-26-05. The priority is between
  # the mkDefault of ../nixos-26-05/core/nix.nix and the normal priority of
  # an image layered on this one.
  system.autoUpgrade.flake = lib.mkOverride 900 "github:machine0-io/images#nixos-26-05-loaded";

  environment.etc = {
    "nixos/nixos-26-05-loaded".source = lib.cleanSource ./.;
    "nixos/configuration.nix".text = ''
      { ... }:
      {
        imports = [ /etc/nixos/nixos-26-05-loaded ];

        # Hash-pinned at image build time from the flake input's narHash,
        # so a runtime nixos-rebuild reading this file cannot be tricked
        # into evaluating a substituted nixpkgs-unstable tree.
        ${overlays.unstableText}
      }
    '';
  };

  # Login shell switches to zsh in the loaded profile. mkForce because
  # core/users.nix sets shell at the same priority.
  users.users.nix.shell = lib.mkForce pkgs.zsh;

  # Sets ~/.gitconfig's [user] identity from the machine0 profile's
  # GIT_USER_NAME/GIT_USER_EMAIL (~/.machine0/env.sh, same inject payload as
  # CLONE_REPOS_ON_INIT in ./development/clone-repos.nix) so a first `git commit`/push
  # doesn't hit git's "Please tell me who you are" prompt. After (not
  # Requires): a VM without a payload, or without these vars set, must still
  # boot clean — git simply stays unconfigured until a real commit needs it.
  systemd.services.machine0-git-identity = {
    description = "Set git user.name/user.email from the profile's GIT_USER_NAME/GIT_USER_EMAIL";
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.git ];
    script = ''
      set -eu
      ENV_FILE="$HOME/.machine0/env.sh"
      if [ ! -r "$ENV_FILE" ]; then
        echo "$ENV_FILE not present; nothing to do"
        exit 0
      fi
      # shellcheck disable=SC1090
      . "$ENV_FILE"
      if [ -n "''${GIT_USER_NAME:-}" ]; then
        git config --global user.name "$GIT_USER_NAME"
      fi
      if [ -n "''${GIT_USER_EMAIL:-}" ]; then
        git config --global user.email "$GIT_USER_EMAIL"
      fi
    '';
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "nix";
      Group = "users";
    };
    unitConfig = {
      After = [ "machine0-profile-inject.service" ];
    };
  };

  # Normal priority (100) overrides base's mkDefault (1000).
  machine0.motd.text = import ../nixos-26-05/lib/mkMotd.nix {
    title = "[ m0 ] NixOS ${config.system.nixos.release} · Loaded";
    body = [
      "Built with the #loaded profile, fork to customize:"
      "-> https://github.com/machine0-io/images"
    ];
  };
}
