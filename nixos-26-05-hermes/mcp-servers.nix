# Declares the gateway's extra MCP servers from ./mcp-servers.json.
#
# That file is the standard `{ "mcpServers": { ... } }` block every MCP
# server's README publishes, so adding one is: paste its entry into the JSON,
# replace each secret VALUE with a `${VAR}` placeholder, set VAR in the
# machine0 profile, commit, merge to main. This module is the only
# translation between that shape and `services.hermes-agent.mcpServers`.
#
# Two things it does that a bare paste would get wrong on this box:
#
# - **Launchers become absolute store paths.** The gateway's unit PATH is
#   upstream's own short list (hermes, bash, coreutils, git, ...) — it does
#   NOT include /run/current-system/sw/bin, so a bare `npx` only resolves if
#   hermes-agent happens to have a managed copy (tools/mcp_tool_config.py:
#   _resolve_stdio_command) and otherwise fails at spawn. An absolute
#   `command` is passed through untouched and its directory is prepended to
#   the child's PATH, which is also how `npx` finds `node`. Anything not in
#   `launchers` below is left as written.
#
# - **Secrets stay out of the repo and the nix store.** hermes-agent resolves
#   `${VAR}` recursively through a server's config — `env` values included —
#   at MCP-load time (tools/mcp_tool_config.py:_interpolate_env_vars), from
#   the same .env the machine0 profile deploy feeds. The `env` block is also
#   the ONLY way a credential reaches a stdio server: the child gets a
#   filtered environment (_build_safe_env: PATH, HOME, LANG, XDG_*, ...), not
#   the gateway's. An unset VAR is left as the literal `${VAR}` string.
#
# Removing a server from the JSON does not remove it from the machine — the
# config merge of hermes-agent is additive and never deletes, so the entry
# stays in /var/lib/hermes/.hermes/config.yaml and the gateway keeps loading
# it. Nothing here prunes it: delete it from that file by hand, or bring back
# the activation script that machine0-io/agents had for this
# (nix/mcp-prune.nix).
{
  config,
  pkgs,
  lib,
  ...
}:
let
  declared = (builtins.fromJSON (builtins.readFile ./mcp-servers.json)).mcpServers or { };

  # The node that ../nixos-26-05-loaded/development/services.nix already
  # installs, rather than a second one of another version. `uv` is likewise
  # the one in ../nixos-26-05-loaded/development/packages.nix.
  nodejs = config.programs.npm.package;

  launchers = {
    npx = "${nodejs}/bin/npx";
    npm = "${nodejs}/bin/npm";
    node = "${nodejs}/bin/node";
    uvx = "${pkgs.uv}/bin/uvx";
    uv = "${pkgs.uv}/bin/uv";
  };

  # The keys upstream's mcpServers submodule accepts as plain values. A typo
  # or an unsupported key fails the build here, by name, instead of being
  # dropped silently.
  allowedKeys = [
    "command"
    "args"
    "env"
    "url"
    "headers"
    "auth"
    "enabled"
    "timeout"
    "connect_timeout"
  ];

  toServer =
    name: srv:
    let
      unknown = lib.subtractLists allowedKeys (builtins.attrNames srv);
    in
    if unknown != [ ] then
      throw "nixos-26-05-hermes/mcp-servers.json: server '${name}' has unsupported key(s): ${lib.concatStringsSep ", " unknown}"
    else
      srv // lib.optionalAttrs (srv ? command) { command = launchers.${srv.command} or srv.command; };
in
{
  services.hermes-agent.mcpServers = lib.mapAttrs toServer declared;
}
