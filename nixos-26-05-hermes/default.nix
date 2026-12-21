# Hermes — nixos-26-05-loaded + the Hermes Agent gateway of m0-agent-brain
# (Telegram + Slack, Anthropic model), autostarting on boot. Ported from
# machine0-io/agents (`.#brain`).
#
# What this directory declares is the gateway only. The dev stack, the `nix`
# user, the machine0 CLI and the Playwright browsers come from
# ../nixos-26-05-loaded, the banner renderer from ../nixos-26-05/lib/mkMotd.nix,
# and the `hermes` CLI + services.hermes-agent module from the hermes-agent
# input of the root flake.
#
#   ./env-sync.nix     — rebuilds $HERMES_HOME/.env when a profile deploy
#                        rewrites the credentials file
#   ./mcp-servers.nix  — extra MCP servers, from ./mcp-servers.json
#   ./yc.nix           — the `yc` (Bookface) CLI
#   ./grok.nix         — the `grok` (xAI) CLI
#
# TRUST MODEL: the agent owns this VM, root included. It runs as the login
# user with command approvals off, and `nix` has passwordless sudo, so
# anyone who can message the bot can do anything on the machine. Keep
# nothing on it that the agent must not read, change or destroy, and put
# only credentials in its machine0 profile that it may use. The boundary is
# the VM, not anything inside it. See "Service identity" below for why.
#
# Design goal: declare EVERYTHING here except secret values. The interactive
# `hermes setup` / `hermes gateway setup` wizards write state outside this
# repo (~/.hermes/config.yaml, ad-hoc installs) that a rebuild can't see
# and doesn't reproduce — that's what made the gateway unstable last time.
#
# Credentials come from the machine0 "hermes" profile
# (`machine0 profiles get hermes`), not a file in this repo. `machine0
# profiles deploy m0-agent-brain -p hermes` writes that profile's env vars, in plain
# KEY=VALUE form, to /home/nix/.ssh/environment on the VM (this is machine0's
# own NixOS deploy mechanism — see fdmtl/machine0's
# providers/cloud-init.ts:renderUserEnvFileCommands). We just point
# services.hermes-agent.environmentFiles at that path. Nothing secret ever
# touches this repo, the nix store, or a file we manage ourselves.
{
  pkgs,
  lib,
  inputs,
  ...
}:
let
  # The machine this image is the definition of, and the machine0 profile
  # whose credentials it runs on (`machine0 profiles deploy <name> -p
  # <profile>`). The single source for the hostname and the login banner.
  machineName = "m0-agent-brain";
  machineProfile = "hermes";
in
{
  imports = [
    ../nixos-26-05-loaded
    ../nixos-26-05-loaded/development/playwright-mcp.nix
    inputs.hermes-agent.nixosModules.default
    ./env-sync.nix
    ./mcp-servers.nix
    ./yc.nix
    ./grok.nix
  ];

  # Safe to declare: ../nixos-26-05/core/networking.nix sets
  # `networking.hostName = lib.mkDefault ""` (so no conflict), and the
  # machine0-set-hostname service of ../nixos-26-05/machine0.nix sets the
  # *runtime* hostname at boot by parsing `hostName = "..."` out of the
  # user-data — which is the VM name, the same value as this. Declaring it
  # also gives the system a recognisable derivation name
  # (nixos-system-m0-agent-brain-...) instead of nixos-system-unnamed-...
  networking.hostName = machineName;

  # ── Shown on SSH login ──
  # mkForce (50) overrides nixos-26-05-loaded's normal priority (100).
  machine0.motd.text = lib.mkForce (
    import ../nixos-26-05/lib/mkMotd.nix {
      title = "[ m0 ] ${machineName} · Hermes Agent ☤";
      body = [
        "Telegram + Slack gateway. Autostarts. Runs as you (nix)."
        ""
        "$ hermes status"
        "$ journalctl -u hermes-agent -f"
        "$ machine0 profiles deploy ${machineName} -p ${machineProfile}   # creds, auto-reloads"
        ""
        "Config is nix-only — `hermes setup`/`model`/`config set` all refuse."
        "Change it in nixos-26-05-hermes/ of the repository below, merge to main."
        "-> https://github.com/machine0-io/images"
      ];
    }
  );

  # Auto-upgrade tracks this image, not nixos-26-05-loaded. Normal priority
  # overrides the one that nixos-26-05-loaded sets.
  #
  # machine0-io/agents turned the nightly upgrade OFF, because there it
  # pulled the stock upstream flake and would have reverted the machine to a
  # plain profile. Here the output it pulls IS this definition, so the reason
  # is gone and the gateway follows `main` like every other image.
  system.autoUpgrade.flake = "github:machine0-io/images#nixos-26-05-hermes";

  # The gateway makes outgoing connections only (Telegram, Slack, the model,
  # MCP servers). Keep 80 and 443 closed, and ports below 1024 privileged:
  # without this, anything the agent starts on 80 or 443 is on the internet.
  machine0.webPorts.enable = false;

  services.hermes-agent = {
    enable = true;

    # ── Service identity: the login user, not a dedicated service account ──
    # The agent's job on this box is to drive tools whose credentials machine0
    # deploys for us: `machine0 profiles deploy` writes the profile's connected
    # "system" integrations (machine0-cli, github, ...) into /home/nix/.machine0,
    # /home/nix/.config/gh, ... as 0600 nix:users, and an interactive `yc` /
    # `grok login` writes /home/nix/.yc, /home/nix/.grok.
    #
    # Running the gateway under its own `hermes` account meant none of that was
    # readable (/home/nix is 0700), so every such CLI needed a per-tool systemd
    # path unit copying credentials into ${HERMES_HOME}/home — see the now
    # deleted yc-sync.nix / grok-sync.nix. That doesn't scale: each new
    # integration needs another sync module, and a missing one presents as the
    # agent reporting "Not authenticated" for a credential sitting right there
    # on disk (hit live 2026-08-19 — the agent could run `machine0 ls` but not
    # authenticate it, while /home/nix/.machine0/auth-token was already
    # deployed). Running as `nix` deletes the whole problem class: one
    # identity, one home, no copies.
    #
    # createUser = false because ../nixos-26-05/core/users.nix already
    # declares `nix` (uid 1000, gid 100 "users") — upstream's user/group
    # creation block is guarded on this flag (hermes-agent's
    # nix/nixosModules.nix:557).
    #
    # This DOES hand the agent root, and that is accepted: the VM is treated
    # as fully owned by the agent (see TRUST MODEL in the file header).
    # `nix` holds `(ALL) SETENV: NOPASSWD: ALL`. Upstream's unit sets
    # NoNewPrivileges = true, so a direct `sudo` from the agent's terminal
    # tool fails — but that covers only the service's own process tree and
    # is NOT a boundary. The agent can write anywhere in /home/nix
    # (ReadWritePaths below), so it can reach a process outside the unit
    # that sudo works in: add a key to ~/.ssh/authorized_keys and
    # `ssh nix@localhost`, edit a shell rc file that the next login runs, or
    # start a unit in the user's systemd manager. Closing one of these routes
    # leaves the others; the real fix would be a separate service account,
    # which is what this section explains the move away from.
    user = "nix";
    group = "users";
    createUser = false;

    # Puts `hermes` on PATH and exports HERMES_HOME system-wide, so any
    # interactive troubleshooting shares state with the gateway service
    # instead of creating a second ~/.hermes/. This is the only place the
    # CLI is installed from: no separate environment.systemPackages entry.
    addToSystemPackages = true;

    # model.default has to be declared here, not picked interactively: when
    # HERMES_MANAGED=true (which the module always sets), `hermes model` and
    # `hermes config set` both hard-refuse ("this Hermes installation is
    # managed by NixOS") — verified live. Leaving model.default unset also
    # isn't a harmless "pick it later": the primary chat model still falls
    # back to a hardcoded default and works, but auxiliary tasks (context
    # compression, title generation) resolve via a *separate* chain whose
    # first step is "the user's main provider + main model" — with no main
    # model configured, that step can't fire, aux resolution falls through
    # to OpenRouter/Nous/etc (none configured here) and the gateway logs
    # "No auxiliary LLM provider configured" on every turn. Setting a real
    # model here lets aux tasks reuse the same Anthropic credentials.
    # Confirmed live and current via https://api.anthropic.com/v1/models.
    settings.model = {
      provider = "anthropic";
      # Opus 5 over Sonnet 5/Fable 5 (2026-08-15 comparison): Opus 5 beats
      # Fable 5 (Anthropic's Mythos-class tier, above Opus) on the
      # broad-reasoning benchmarks that matter for Hermes's actual workload
      # (research/tool-use/synthesis, not dedicated coding-agent work where
      # Sonnet 5 is the better value) — SOTA on Frontier-Bench v0.1, 3x
      # next-best on ARC-AGI-3 — while costing half of Fable 5's per-token
      # price and without Fable 5's public-release quirk of silently
      # blocking + falling back to Opus 4.8 on certain topics (cybersecurity,
      # biology). Trade-off: higher cost/latency per message than Sonnet 5.
      default = "claude-opus-5";
    };

    # Auxiliary tasks reusing the main model (above) hit a second bug: four
    # call sites (title_generator.py, session_search_tool.py, tools/approval.py,
    # tools/vision_tools.py's vision_analyze_tool) hardcode `temperature=` on
    # the LLM call, and Anthropic's "5"-generation models reject an explicit
    # temperature outright — confirmed directly against the real API for all
    # three "5"-gen models we could pick as main (claude-opus-5, claude-sonnet-5,
    # claude-fable-5 all 400 with "temperature is deprecated for this model"),
    # so this isn't a Sonnet-specific quirk that goes away if model.default
    # changes. claude-haiku-4-5-20251001 (an older model, already hermes-agent's
    # own default aux model before we set model.default) accepts it fine.
    # context_compressor.py doesn't pass temperature at all, so compression
    # is unaffected regardless of model — only these four tasks need pinning
    # to a temperature-compatible model.
    #
    # vision was missed the first time around and only surfaced live once a
    # Slack user attached images: vision_analyze_tool has no auxiliary.vision
    # config, so it silently resolves to the main model + its own hardcoded
    # temperature=0.1 → every vision_analyze call 400s with
    # "`temperature` is deprecated for this model." (confirmed in
    # /var/lib/hermes/.hermes/logs/errors.log). Setting a model here fixes
    # that outright, and — as a useful side effect — image_routing.py's
    # decide_image_input_mode() treats a configured auxiliary.vision.model as
    # an explicit opt-in and routes ALL user-attached images through this
    # (now-working) text/vision_analyze pipeline instead of attaching raw
    # image bytes natively to the main model. That's a deliberate hardening
    # here, not just a side effect: a separate, unrelated Slack failure that
    # same day ("Could not process image", 400, non-retryable) could not be
    # reproduced afterward replaying the exact same images directly against
    # the real Anthropic API (individually, combined, and duplicated, all
    # against claude-sonnet-5) — it looks like a transient rejection on
    # Anthropic's side, but hermes-agent's error_classifier.py treats that
    # message as non-retryable format_error and never retries the same call,
    # so a transient blip surfaces as a hard failure. Routing through the
    # text pipeline trades a little visual fidelity for a second, independent
    # code path that isn't the one that failed.
    settings.auxiliary = {
      title_generation.model = "claude-haiku-4-5-20251001";
      session_search.model = "claude-haiku-4-5-20251001";
      approval.model = "claude-haiku-4-5-20251001";
      vision.model = "claude-haiku-4-5-20251001";
    };

    # ── No interactive approval for dangerous commands ──
    # Upstream defaults to `approvals.mode = "manual"`: any command matching
    # DANGEROUS_PATTERNS (tools/approval.py) is held and the agent posts an
    # "⚠️ This command is potentially dangerous … asking the user for
    # approval" message, waiting on a `/approve` reply before it can run.
    #
    # That default assumes a human sitting at a CLI. These boxes are
    # headless gateways: the agent is driven over Telegram/Slack, and it
    # also runs cron jobs with nobody in the loop at all. In practice the
    # prompt is pure friction — every routine `git reset --hard`, `rm -rf`
    # of a build dir, or `chmod -R` stalls the turn until the operator
    # notices and types `/approve`, and a cron job hitting one just fails
    # (cron_mode defaults to "deny").
    #
    # "off" is upstream's own supported value for this — it's the config
    # equivalent of `--yolo` / `/yolo`, checked in
    # tools/approval.py:check_all_command_guards() *before* the CLI/gateway/
    # cron branching, so it covers gateway turns and cron runs alike and
    # `approvals.cron_mode` becomes moot.
    #
    # What still holds with it off is a guard against accidents, not a
    # security boundary: detect_hardline_command() fires unconditionally,
    # ahead of the yolo/mode=off bypass, so a literal `rm -rf /`, mkfs, dd to
    # a raw device, shutdown/reboot, fork bomb or `kill -1` is refused. It
    # matches command text, so it does not stop an agent that means to do
    # one of these. The blast radius is the whole VM, root included (see
    # TRUST MODEL in the file header).
    #
    # Written as a quoted Nix string on purpose: YAML 1.1 parses a bare
    # `off` as boolean false. hermes-agent works around that anyway
    # (_normalize_approval_mode maps False → "off"), but the generated
    # config.yaml round-trips as a string this way.
    settings.approvals.mode = "off";

    # Sourced from the machine0 "hermes" profile — see file header. This path
    # is only ever written by `machine0 profiles deploy`, never by us.
    environmentFiles = [ "/home/nix/.ssh/environment" ];

    # Point the browser tool at nixpkgs' own Chromium instead of letting
    # agent-browser download a generic-Linux prebuilt one (which would need
    # its exact runtime dependency graph guessed via nix-ld, and can go
    # stale independently of this package). nixpkgs' build is already
    # patched for NixOS — no nix-ld involvement needed for this binary at
    # all. AGENT_BROWSER_EXECUTABLE_PATH is agent-browser's own documented
    # override for exactly this (`agent-browser --help`).
    environment.AGENT_BROWSER_EXECUTABLE_PATH = "${pkgs.chromium}/bin/chromium";

    # Slack home channel: where cron results and cross-platform messages
    # land. It is not declared here. SLACK_HOME_CHANNEL and
    # SLACK_HOME_CHANNEL_NAME are variables of the machine0 profile, and
    # reach the gateway through environmentFiles above, like the
    # credentials. Without them a freshly built gateway greets the first
    # Slack message with "No home channel is set … type /hermes sethome".
    #
    # The profile is the source of truth: gateway/config.py's env override
    # replaces whatever `/hermes sethome` persisted to config.yaml
    # (platforms.slack.home_channel) on every gateway start, so changing the
    # home channel means `machine0 env set` and a profile deploy, not
    # /sethome. The bot must be a member of the channel to post there.

    # The machine0 "hermes" profile's own aggregated MCP endpoint (whatever
    # integrations are attached to that profile — GitHub, custom MCP
    # servers, etc). Auth is `x-api-key` (machine0's documented header auth
    # for non-browser MCP clients — the OAuth path is for interactive
    # clients only, not a fit for a headless gateway).
    #
    # Both `url` and the header value are literal `${VAR}` placeholders, NOT
    # the real values — verified live that hermes-agent's actual MCP loader
    # (tools/mcp_tool.py:_interpolate_env_vars) resolves `${VAR}` recursively
    # in server configs, including headers *and* url, from os.environ at
    # load time. `machine0 profiles deploy` writes both MACHINE0_API_KEY and
    # MACHINE0_MCP_URL as plain env vars, so nix hardcodes neither value —
    # no silent drift if the profile is ever renamed.
    mcpServers.machine0-hermes-profile = {
      url = "\${MACHINE0_MCP_URL}";
      headers."x-api-key" = "\${MACHINE0_API_KEY}";
    };
  };

  # HOME has to follow the service user, not the state dir. Upstream sets
  # `environment.HOME = cfg.stateDir` (its nix/nixosModules.nix:749) on the
  # assumption that a service account's home *is* its state dir. Here the
  # state deliberately stays in /var/lib/hermes — there's no reason to move
  # 13M of live sessions + state.db — while the credentials the agent needs are in the real
  # /home/nix. mkForce because that's a plain attribute definition with no
  # merge rule of its own.
  systemd.services.hermes-agent.environment.HOME = lib.mkForce "/home/nix";

  # ProtectSystem = "strict" (upstream) mounts everything outside
  # ReadWritePaths read-only, and ProtectHome = false only *unhides* /home —
  # it does not make it writable. Without this the agent could read
  # /home/nix/.machine0 but not write anything under $HOME, breaking every
  # tool that caches or logs in there (npm, gh, agent-browser's ~/.cache).
  # systemd's unitOption merges list definitions by concatenation, so this
  # appends to upstream's [ stateDir workingDirectory ].
  systemd.services.hermes-agent.serviceConfig.ReadWritePaths = [ "/home/nix" ];

  # One-time on-disk convergence for a machine that previously ran as the
  # `hermes` service account. Both halves are no-ops once they've run, and
  # neither deletes anything:
  #
  #  1. /var/lib/hermes was built 2770 hermes:hermes, and upstream's
  #     activation only chowns the *top-level* dirs (nixosModules.nix:617) —
  #     files inside sessions/, memories/, cron/, plus state.db and .env,
  #     stay hermes-owned with group hermes, which the nix-run gateway can no
  #     longer read now that `nix` has left that group. The guard is a find
  #     for any non-nix-owned path rather than a stat of one directory,
  #     because upstream's own activation script may have already chowned the
  #     top-level dirs by the time this runs (both are stringAfter [ "users" ],
  #     so their relative order isn't guaranteed).
  #
  #  2. ${HERMES_HOME}/home is hermes-agent's "profile HOME" opt-in
  #     (hermes_constants.get_subprocess_home()): while that directory exists,
  #     the terminal tool redirects subprocess HOME *there* — straight back
  #     into a home the credentials aren't in. So it has to go, and it has to
  #     go entirely: one surviving entry keeps the feature switched on. Moved
  #     aside wholesale rather than deleted, because on m0-hermes it held a
  #     real ~/.yc + ~/.grok placed out of band — both verified byte-identical
  #     to the /home/nix copies before this ran, so the retired directory is
  #     duplicates and is safe to delete by hand.
  system.activationScripts.hermes-run-as-nix = {
    deps = [ "users" ];
    text = ''
      if [ -d /var/lib/hermes ] \
        && [ -n "$(${pkgs.findutils}/bin/find /var/lib/hermes ! -user nix -print -quit)" ]; then
        ${pkgs.coreutils}/bin/chown -R nix:users /var/lib/hermes
      fi

      if [ -d /var/lib/hermes/.hermes/home ]; then
        ${pkgs.coreutils}/bin/rm -d /var/lib/hermes/.hermes/home 2>/dev/null \
          || ${pkgs.coreutils}/bin/mv -T --backup=numbered \
               /var/lib/hermes/.hermes/home /home/nix/.hermes-profile-home-retired
        ${pkgs.coreutils}/bin/chown -R nix:users /home/nix/.hermes-profile-home-retired \
          2>/dev/null || true
      fi
    '';
  };

  # Gone with the two-identity split, and listed here only so nobody
  # reintroduces them: `users.users.nix.extraGroups = [ "hermes" ]`, the
  # `sudo -u hermes` wrapper that shadowed `hermes` on PATH, and the
  # `hermes-admin` alias for it. Plain `hermes` from addToSystemPackages is
  # now the real CLI, run by the same user against the same state as the
  # gateway, with HERMES_HOME exported system-wide. The old `hermes status`
  # crash — an unhandled PermissionError from upstream hermes_cli/status.py
  # stat()ing cron/jobs.json after the cron scheduler re-asserted 0700 on
  # ~/.hermes/cron — can't recur either, because `nix` owns that directory.

  # Browser tool fix: Hermes shells out to the `agent-browser` npm CLI
  # (npx-fetched — not in nixpkgs), which ships a prebuilt generic-Linux
  # native binary. NixOS has no /lib64/ld-linux-x86-64.so.2, so it can't run
  # it at all — verified live:
  #   Could not start dynamically linked executable: .../agent-browser-linux-x64
  #   NixOS cannot run dynamically linked executables intended for generic
  #   linux environments out of the box. https://nix.dev/permalink/stub-ld
  # nix-ld is NixOS's standard fix for exactly this (arbitrary downloaded
  # native binaries expecting an FHS layout) — it's what that error message
  # itself points at. The library list is the standard Playwright/Puppeteer
  # Chromium runtime-dependency set (agent-browser manages a Chromium child
  # process once its own CLI can run at all).
  programs.nix-ld.enable = true;
  programs.nix-ld.libraries = with pkgs; [
    stdenv.cc.cc
    zlib
    icu
    openssl
    curl
    expat
    glib
    nspr
    nss
    dbus
    at-spi2-atk
    atk
    cups
    libdrm
    gtk3
    pango
    cairo
    gdk-pixbuf
    mesa
    # libgbm used to be part of mesa and is now its own package in nixpkgs, so
    # a library set written against the old layout silently lost it. It is the
    # ONE library Playwright's downloaded Chromium was still missing here:
    # verified live by exec'ing that binary under nix-ld, which failed with
    # "libgbm.so.1: cannot open shared object file" and then launched cleanly
    # with libgbm alone added (each of the other usual Playwright suspects —
    # at-spi2-core, libxshmfence, libglvnd, libXi, libXtst, systemd/libudev —
    # turned out to be unnecessary). Don't trust plain `ldd` when diagnosing
    # this: it searches the default loader path, not NIX_LD_LIBRARY_PATH, so it
    # reports ~26 "not found" libs that nix-ld actually resolves fine.
    libgbm
    alsa-lib
    libxkbcommon
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxrandr
  ];
}
