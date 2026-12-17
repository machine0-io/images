# System — toplevel tag and /etc/nixos baking so a non-flake nixos-rebuild
# on the live VM still works.
#
# The flake files and this directory are baked into /etc/nixos. Each image
# directory layered on this one adds itself the same way. Directories pass
# through `lib.cleanSource` so editor backups, result symlinks, and .git
# aren't copied into the store: they would change the system toplevel.
#
# `system.nixos.tags = [ "machine0" ]` lives here (not in image.nix) so
# the toplevel hash is identical whether we're building an image or
# rebuilding on a live VM.
{ lib, ... }:
{
  system.nixos.tags = [ "machine0" ];

  environment.etc = {
    "nixos/flake.nix".source = ../../flake.nix;
    "nixos/flake.lock".source = ../../flake.lock;
    "nixos/nixos-26-05".source = lib.cleanSource ../.;
    # mkDefault: the text option merges by concatenation, so a directory
    # layered on this one replaces the file at normal priority.
    "nixos/configuration.nix".text = lib.mkDefault ''
      { ... }:
      {
        imports = [ /etc/nixos/nixos-26-05 ];
      }
    '';
  };
}
