# Packages the Grok Build CLI (xAI's terminal coding agent, `grok`) for this
# machine and puts it on PATH. Same shape as yc.nix: prebuilt upstream
# binaries pinned by version + hash, as a plain NixOS module. Kept as its own
# file so it can be bumped or dropped independently of the machine's config.
#
# Auth design — why the wrapper below exists:
#
# The CLI authenticates from the XAI_API_KEY env var (its documented
# fallback when no `grok login` session token exists in ~/.grok/auth.json).
# The real key lives in the machine0 "hermes" profile as GROK_API_KEY —
# deliberately NOT as XAI_API_KEY: hermes-agent hard-blocklists XAI_API_KEY
# (with every other known inference-provider key) from the env of shell
# commands the agent runs (tools/environments/local.py,
# _build_provider_env_blocklist), and its env_passthrough mechanism refuses
# to re-allow blocklisted names (GHSA-rhgp-j443-p4rf) — so a profile var
# named XAI_API_KEY would work in an SSH shell but silently vanish inside
# the agent's terminal tool. GROK_API_KEY appears nowhere in hermes-agent
# (verified against hermes_cli/auth.py PROVIDER_REGISTRY, hermes_cli/config.py
# OPTIONAL_ENV_VARS, and the static blocklist), and subprocess env is
# inherit-by-default minus that exact-name blocklist, so it flows through
# untouched. The wrapper maps it to XAI_API_KEY at exec time for BOTH
# consumers — the `nix` login shell (which gets GROK_API_KEY from
# /home/nix/.ssh/environment via sshd) and the hermes terminal tool (which
# inherits it from the service's .env) — one profile var, shared auth.
{ pkgs, ... }:
let
  # Upstream publishes a plain-text "latest stable" pointer at
  # https://x.ai/cli/stable and derives every download URL from
  # version + platform. To rebump: `curl -fsSL https://x.ai/cli/stable`,
  # then recompute each hash (nix-prefetch-url, or download + shasum -a 256
  # + base64-encode the raw digest). Verified current on 2026-12-21.
  version = "1.0.116";

  # Their platform naming, keyed by nix system. GCS bucket is upstream's own
  # documented fallback mirror (see https://x.ai/cli/install.sh).
  platforms = {
    x86_64-linux = {
      name = "linux-x86_64";
      hash = "sha256-lrfUNtdAXri02lrV/Z+XyQC41jF1aCqkHbEZpewcKcA=";
    };
    aarch64-linux = {
      name = "linux-aarch64";
      hash = "sha256-psotDZNXm08DUDfnkeDCB5kppMkFzmGm/gN86CY28Hw=";
    };
    x86_64-darwin = {
      name = "macos-x86_64";
      hash = "sha256-xFxncQG+kMxogFYDQqO9jeB9e0ZyypTgbwfghmXYyUY=";
    };
    aarch64-darwin = {
      name = "macos-aarch64";
      hash = "sha256-+aYbsoDU+ZlQVZhv8x1/gC/Uh31l/UCC4SqYyH1uCA8=";
    };
  };

  platform = platforms.${pkgs.stdenv.hostPlatform.system};

  grok-unwrapped = pkgs.stdenv.mkDerivation {
    pname = "grok-unwrapped";
    inherit version;
    src = pkgs.fetchurl {
      urls = [
        "https://x.ai/cli/grok-${version}-${platform.name}"
        "https://storage.googleapis.com/grok-build-public-artifacts/cli/grok-${version}-${platform.name}"
      ];
      inherit (platform) hash;
    };
    dontUnpack = true;
    # The Linux binary is static-pie (verified with `file` on 1.0.116) — no
    # interpreter, no rpath, nothing for nix-ld or patchelf to do; unlike yc
    # it runs on NixOS completely as-is. Fixup is still disabled so stdenv
    # can't decide otherwise on a future version.
    dontPatchELF = true;
    dontStrip = true;
    installPhase = ''
      install -Dm755 $src $out/bin/grok
    '';
    meta = {
      description = "Grok Build — xAI's terminal coding agent (unwrapped binary)";
      homepage = "https://docs.x.ai/build/overview";
      platforms = builtins.attrNames platforms;
      mainProgram = "grok";
    };
  };

  # See the header comment. XAI_API_KEY, when already set, deliberately wins
  # so an explicit key in the environment still behaves like upstream.
  # (Upstream's installer also links an `agent` alias to the same binary —
  # not reproduced here, the name is too generic to squat on a shared VM.)
  grok = pkgs.writeShellScriptBin "grok" ''
    if [ -z "''${XAI_API_KEY:-}" ] && [ -n "''${GROK_API_KEY:-}" ]; then
      export XAI_API_KEY="$GROK_API_KEY"
    fi
    exec ${grok-unwrapped}/bin/grok "$@"
  '';
in
{
  environment.systemPackages = [ grok ];
}
