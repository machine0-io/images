# Packages the YC CLI (search Bookface, chat with the YC Agent) for this
# machine and puts it on PATH. Copied from github:andrewgazelka/yc's
# flake.nix — an unofficial Nix wrapper around YC's own pre-built `yc`
# binaries — and adapted from a flake package output into a plain NixOS
# module, like every other package of this repository.
#
# Kept as its own file/module (not folded into default.nix) so it can be
# bumped or dropped independently of the rest of the machine's config.
{ pkgs, ... }:
let
  # Upstream pins one version for all 4 platforms and derives every
  # download URL from it. Its installer reads the current version from a
  # plain-text pointer:
  # https://bookface-public.s3.us-west-2.amazonaws.com/cli/latest
  # (0.0.32 on 2026-12-21). To rebump: read that pointer, then recompute
  # every hash below (e.g. `nix-prefetch-url --type sha256 <url>`, or
  # download + `shasum -a 256` + base64-encode the raw digest by hand).
  version = "0.0.32";

  srcs = {
    x86_64-linux = {
      url = "https://bookface-public.s3.us-west-2.amazonaws.com/cli/${version}/yc-linux-x64";
      hash = "sha256-OISBOZ3F+oAkNafRtxLGO3hoBAD8apXoWY2ANzNNS/M=";
    };
    aarch64-linux = {
      url = "https://bookface-public.s3.us-west-2.amazonaws.com/cli/${version}/yc-linux-arm64";
      hash = "sha256-daUZ92ru1BNGfoRF6HHMGx2Avdy3ttQT8ZvG2If4pgQ=";
    };
    x86_64-darwin = {
      url = "https://bookface-public.s3.us-west-2.amazonaws.com/cli/${version}/yc-darwin-x64";
      hash = "sha256-q5Kk08RCVM9b8WdY/45Mln0aXtugbOqWNqWaZ52TOHM=";
    };
    aarch64-darwin = {
      url = "https://bookface-public.s3.us-west-2.amazonaws.com/cli/${version}/yc-darwin-arm64";
      hash = "sha256-FOGOsHlK4mo0HmEHHDjcAC0/h5gaP+/EmfqJVtIT1ms=";
    };
  };

  inherit (pkgs.stdenv.hostPlatform) system;

  yc = pkgs.stdenv.mkDerivation {
    pname = "yc";
    inherit version;
    src = pkgs.fetchurl srcs.${system};
    dontUnpack = true;
    # Deliberately NOT using autoPatchelfHook here (upstream's own flake
    # does, for x86_64-linux/aarch64-linux) — verified live on m0-hermes
    # that it silently breaks this binary. `yc` is a Bun-compiled
    # single-file executable: Bun appends the actual bundled app as
    # trailer data after the ELF and locates it at startup by its own
    # offset/footer convention. autoPatchelfHook's interpreter/rpath
    # rewrite grows the file (confirmed: +104 bytes vs. the fetched
    # original) and shifts that footer, so the patched binary can't find
    # its own bundle and silently falls back to acting like plain `bun`
    # instead of the `yc` CLI — `yc --version`/`--help` printed Bun's own
    # help text, not YC's. `dontPatchELF` additionally stops stdenv's
    # generic fixup phase from doing the same thing by default.
    #
    # The actual problem autoPatchelfHook was solving — this being a
    # generic-Linux binary with no /lib64/ld-linux-x86-64.so.2 on NixOS —
    # is already solved machine-wide by `programs.nix-ld.enable` in
    # default.nix (added for agent-browser's own npx-fetched binary), so
    # installing the untouched upstream bytes and leaning on nix-ld is
    # both simpler and correct.
    dontPatchELF = true;
    dontStrip = true;
    installPhase = ''
      install -Dm755 $src $out/bin/yc
    '';
    meta = {
      description = "YC CLI - search Bookface and chat with the YC Agent";
      homepage = "https://bookface.ycombinator.com";
      platforms = builtins.attrNames srcs;
      mainProgram = "yc";
    };
  };
in
{
  environment.systemPackages = [ yc ];
}
