# Keeps $HERMES_HOME/.env in sync with /home/nix/.ssh/environment (the file
# `machine0 profiles deploy` writes) indefinitely, instead of only at nix
# activation time.
#
# Why this is needed — the failure it fixes, diagnosed live 2026-08-17:
# the gateway lost the machine0-hermes-profile MCP server ("initial
# connection failed ... giving up", every session), while the exact same
# endpoint answered HTTP 200 to a curl on the same box using the key from
# /home/nix/.ssh/environment. The two keys had diverged:
#
#   /home/nix/.ssh/environment   MACHINE0_API_KEY=<current key>  → 200
#   /var/lib/hermes/.hermes/.env MACHINE0_API_KEY=<revoked key>  → 503
#
# MACHINE0_API_KEY is NOT a stored variable on the "hermes" profile
# (`machine0 env ls -p hermes` doesn't list it) — machine0 mints a fresh one
# into the deployed env file on each `machine0 profiles deploy`, and that
# invalidates the previous one. But upstream's hermes-agent module only
# regenerates .env from environmentFiles inside its *activation script*
# (verified in /run/current-system/activate: it truncates .env, writes the
# nix-declared vars, then appends each environmentFile). So a deploy without
# a following `switch-to-configuration switch` leaves .env holding a revoked
# key, and hermes-agent keeps presenting it — which is exactly the window
# this machine sat in.
#
# Two things made that hard to read from the outside, and are worth
# remembering:
#   1. app.machine0.io answers a revoked key with **503 "Authentication
#      service temporarily unavailable"**, not 401 — so the gateway
#      truthfully reported an upstream outage when the real problem was a
#      stale credential on this box. (A never-issued key does return 401.)
#   2. .env wins over the process environment regardless of what systemd
#      passes in: hermes_cli/env_loader.py:load_hermes_dotenv() loads
#      $HERMES_HOME/.env with `override=True` precisely to "override stale
#      shell-exported values". So adding EnvironmentFile= to the service unit
#      would NOT have fixed this — the stale .env would still win. The file
#      itself has to be corrected.
#
# Mechanism: a systemd path unit watching the deployed env file via inotify,
# running a root oneshot that rebuilds .env byte-for-byte the way the
# activation script does (nix-declared `environment` vars, then each
# `environmentFiles` entry), and restarts hermes-agent only when the content
# actually changed. Every tool is called by full store path: systemd's default
# service PATH has no coreutils, and a missing `cmp` fails the diff guard
# *open*.
#
# Only one direction, so no ping-pong risk: .env is a derived copy and
# nothing here ever writes back to /home/nix/.ssh/environment.
{
  pkgs,
  lib,
  config,
  ...
}:
let
  cfg = config.services.hermes-agent;

  envFile = "/home/nix/.ssh/environment";
  target = "${cfg.stateDir}/.hermes/.env";

  # The nix-declared half of .env, generated exactly as upstream's activation
  # script generates it (attr order is nix's own, i.e. alphabetical, on both
  # sides) so a freshly activated .env compares equal here and we don't
  # restart the gateway for nothing.
  staticEnv = pkgs.writeText "hermes-nix-env" (
    lib.concatMapStrings (n: "${n}=${cfg.environment.${n}}\n") (lib.attrNames cfg.environment)
  );

  syncScript = pkgs.writeShellScript "hermes-env-sync" ''
    set -euo pipefail

    tmp="$(${pkgs.coreutils}/bin/mktemp)"
    trap '${pkgs.coreutils}/bin/rm -f "$tmp"' EXIT

    ${pkgs.coreutils}/bin/cat ${staticEnv} > "$tmp"
    for f in ${lib.escapeShellArgs cfg.environmentFiles}; do
      # A missing or empty env file is a deploy caught halfway (the file is
      # truncated before it is written). Stop here and leave .env as it is:
      # to skip the file and go on would install a .env with no credentials
      # and restart the gateway on it. The write that completes the deploy
      # modifies the file again, which starts this unit again.
      # -s, not -f, so that an empty file counts as missing.
      if [ ! -s "$f" ]; then
        ${pkgs.coreutils}/bin/echo "$f is missing or empty — .env left as it is"
        exit 0
      fi
      ${pkgs.coreutils}/bin/echo "" >> "$tmp"
      ${pkgs.coreutils}/bin/cat "$f" >> "$tmp"
    done

    if [ -f ${target} ] && ${pkgs.diffutils}/bin/cmp -s "$tmp" ${target}; then
      exit 0
    fi

    ${pkgs.coreutils}/bin/install -m 0640 -o ${cfg.user} -g ${cfg.group} "$tmp" ${target}
    ${pkgs.coreutils}/bin/echo "hermes .env changed — restarting hermes-agent"
    ${pkgs.systemd}/bin/systemctl restart hermes-agent.service
  '';
in
{
  systemd.paths.hermes-env-sync = {
    wantedBy = [ "multi-user.target" ];
    pathConfig.PathModified = envFile;
  };
  systemd.services.hermes-env-sync.serviceConfig = {
    Type = "oneshot";
    ExecStart = toString syncScript;
  };
}
