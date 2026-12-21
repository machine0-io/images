# images

The machine0 images. Each directory is one image: a `machine0.json` and what
its build command runs. machine0 builds the image from the directory, and
builds it again on each push to `main`. The reference for the file is
<https://docs.machine0.io/platform/image-manifest>.

| Directory and image | Built from | Builder | What builds it |
|---|---|---|---|
| `ubuntu-26-04-loaded` | `ubuntu-26-04` | `small` | The `loaded.yml` Ansible playbook of the directory |
| `nixos-26-05` | nothing: the build writes a disk image file | `large` (Ubuntu) | `nix build` of the directory |
| `nixos-26-05-loaded` | `nixos-26-05` | `medium` | `nixos-rebuild switch` to the directory |
| `nixos-26-05-hermes` | `nixos-26-05` | `large` | `nixos-rebuild switch` to the directory |
| `nixos-26-05-openclaw` | `nixos-26-05` | `medium` | `nixos-rebuild switch` to the directory |
| `nixos-26-05-nvidia` | `nixos-26-05` | `medium` | `nixos-rebuild switch` to the directory |

## Create the images

The name of an image is the name of its directory. `nixos-26-05` comes first:
the other NixOS images start from it, and a build whose base image does not
exist fails when machine0 reads `machine0.json`.

```bash
machine0 images new ubuntu-26-04-loaded --repo 'github:machine0-io/images?dir=ubuntu-26-04-loaded'
machine0 images new nixos-26-05 --repo 'github:machine0-io/images?dir=nixos-26-05'

# When nixos-26-05 is READY:
machine0 images new nixos-26-05-loaded --repo 'github:machine0-io/images?dir=nixos-26-05-loaded'
machine0 images new nixos-26-05-hermes --repo 'github:machine0-io/images?dir=nixos-26-05-hermes'
machine0 images new nixos-26-05-openclaw --repo 'github:machine0-io/images?dir=nixos-26-05-openclaw'
machine0 images new nixos-26-05-nvidia --repo 'github:machine0-io/images?dir=nixos-26-05-nvidia'
```

`machine0 images get <image>` shows the status of a build, and
`machine0 images versions get <image> <version>` shows its steps.

A push to `main` builds every image at the same time. A NixOS image that
starts from `nixos-26-05` then builds on the version of `nixos-26-05` that is
active at that moment, which is the one from before the push. When a change
to `nixos-26-05/` must reach the other NixOS images in their base too, run
`machine0 images build <image>` for each of them after the new `nixos-26-05`
is active.

## `ubuntu-26-04-loaded`

`build.sh` runs `loaded.yml` on the builder with the roles of `roles/`:

| Role | What it installs |
|---|---|
| `01-core-packages` | apt packages, mise and its runtimes, Docker, the GitHub CLI, the AI agents, nix, and the SSH and VM hardening |
| `02-shell` | zsh, starship and screen for the login user |
| `03-motd` | The SSH banner |
| `06-firewall` | The firewall, with port 22 open, also for the ports that Docker publishes |

The agent CLIs (Claude Code, Codex, the machine0 CLI) are the npm project in
`roles/01-core-packages/files/agents`: `package.json` has their versions, and
`package-lock.json` pins each package and its dependencies by hash.

- The playbook runs as `ubuntu`, not as root. The roles install the user
  tools into the home of the user that runs them, and the build command runs
  as root.
- `loaded.yml` has no reboot at its end: a build cannot reboot its builder.
- A port that a container publishes (`docker run -p`) is closed from the
  internet until the firewall allows it:
  `sudo ufw route allow proto tcp from any to any port <container port>`.
- `build.sh` ends with a cleanup: it empties the machine id and the logs of
  the builder, so a machine made from the image starts with its own.

## The NixOS images

Each image has its directory:

```
nixos-26-05 ─┬→ nixos-26-05-loaded ─┬→ nixos-26-05-hermes
             │                      └→ nixos-26-05-openclaw
             └→ nixos-26-05-nvidia
```

- The `default.nix` of a directory is the NixOS module of its image. It
  imports the directory it is layered on (`imports = [ ../nixos-26-05 ]`).
- `flake.nix` and `flake.lock` at the root are the one flake of all five. It
  has one output per directory, under the name of the directory, so all
  images are built from the same nixpkgs. Each build command names it one
  directory up (`..#nixos-26-05-loaded`): machine0 clones the whole
  repository onto the builder.
- `nixos-26-05/` holds what every image needs: boot, network, SSH, the `nix`
  user, and the machine0 platform module (`machine0.nix`), which installs the
  SSH keys of a machine on its first boot. `image.nix` writes the disk image
  file.
- The firewall of every NixOS image opens SSH only. `nixos-26-05-loaded` and
  the images layered on it have an option for a machine that serves HTTP:
  `machine0.webPorts.enable = true` opens TCP 80 and 443, and lets a process
  without privilege (rootless Docker) bind them.

### How each one is built

- `nixos-26-05` needs no NixOS image to start from. Its builder is Ubuntu:
  the install command installs nix from the Ubuntu archive (`nix-bin`, with
  apt), the build command builds
  `result/*.qcow2.gz`, and machine0 imports that file
  (`image.build.output`). The login user is `nix` (`"sshUser": "nix"`). The
  minimum disk of the image comes from the file, so it starts on every size.
- The other four start a builder from `nixos-26-05`, switch it to their
  directory, and machine0 makes a snapshot of the builder. The disk of the
  builder becomes the minimum disk of the image: built on `medium`, they
  start on VMs with a disk of 60 GB or more. `nixos-26-05-hermes` is built
  on `large`, because its build needs more than the 2 GB of memory of
  `medium`, so it starts on VMs with a disk of 80 GB or more.
- `nixos-26-05-nvidia` has `"gpu": true`, which marks the image as
  GPU-compatible. Its builder has no GPU: the driver-dependent units are
  skipped there.

### `nixos-26-05-hermes`

This image is the definition of one machine, `m0-agent-brain`: the
[Hermes Agent](https://github.com/NousResearch/hermes-agent) gateway for
Telegram and Slack, which starts on boot as the `nix` user. It came from the
`brain` output of `machine0-io/agents`.

| File | What it declares |
|---|---|
| `default.nix` | The `hermes-agent` service: model, approvals, home channel, the MCP endpoint of the profile, and `nix-ld` for the browser tool |
| `env-sync.nix` | A path unit that writes `.env` again and restarts the gateway when `machine0 profiles deploy` changes the credentials |
| `mcp-servers.json`, `mcp-servers.nix` | The other MCP servers, in the standard `mcpServers` shape |
| `yc.nix`, `grok.nix` | The `yc` and `grok` CLIs |

- The dev stack, the banner and the Playwright browsers come from
  `nixos-26-05-loaded` and `nixos-26-05`. The `hermes` CLI and the service
  module come from the `hermes-agent` input of `flake.nix`.
- **The agent owns the VM, root included.** It runs as the login user with
  command approvals off, and `nix` has `sudo` with no password. Anyone who
  can message the bot can do anything on the machine. `NoNewPrivileges` on
  the service stops a direct `sudo`, but it is not a boundary: the agent can
  write to `/home/nix`, and from there it can get a session where `sudo`
  works. Keep nothing on the machine that the agent must not read or
  destroy, and put only credentials in the profile that it may use.
- No secret is in the repository. The credentials are the variables of the
  machine0 profile `hermes`: `machine0 profiles deploy m0-agent-brain -p hermes`.
  Do not run two machines on this profile at the same time: they share the
  Telegram and Slack bot tokens.
- The configuration is in nix only: `hermes setup`, `hermes model` and
  `hermes config set` refuse on this image.
- The gateway makes outgoing connections only, so the image leaves
  `machine0.webPorts.enable` off.

### Nightly upgrades

A machine made from one of these images upgrades itself each night from the
flake of this repository, at the output of its image:
`github:machine0-io/images#nixos-26-05-loaded` for `nixos-26-05-loaded`
(`system.autoUpgrade.flake`, in `nixos-26-05/core/nix.nix` and in the
`default.nix` of each other image). A change merged to `main` therefore
reaches the machines that exist on their next night, with no new image.

### Check a change

```bash
nix eval --raw '.#nixosConfigurations.nixos-26-05-loaded.config.system.build.toplevel.drvPath'
```

CI evaluates all five and the disk image of `nixos-26-05` on each pull
request. It builds nothing. A new file must be added to git before the flake
can see it.
