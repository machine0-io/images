# images

The machine0 images. Each directory is one image: a `machine0.json` and what
its build command runs. machine0 builds the image from the directory, and
builds it again on each push to `main`. The reference for the file is
<https://docs.machine0.io/platform/image-manifest>.

| Directory and image | Built from | Builder | What builds it |
|---|---|---|---|
| `ubuntu-26-04-loaded` | `ubuntu-26-04` | `small` | The `loaded` Ansible playbook of [machine0-ubuntu](https://github.com/fdmtl/machine0-ubuntu) |
| `nixos-26-05` | nothing: the build writes a disk image file | `large` (Ubuntu) | `nix build` of the directory |
| `nixos-26-05-loaded` | `nixos-26-05` | `medium` | `nixos-rebuild switch` to the directory |
| `nixos-26-05-hermes` | `nixos-26-05` | `medium` | `nixos-rebuild switch` to the directory |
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

`build.sh` fetches [machine0-ubuntu](https://github.com/fdmtl/machine0-ubuntu)
at the commit that it pins, and runs `loaded.yml` on the builder with the
roles of that repository. To take a newer playbook, move `PLAYBOOK_COMMIT` in
`build.sh`.

Three things are different from `machine0 provision` with that repository:

- The playbook runs as `ubuntu`, not as root. The roles install the user
  tools into the home of the user that runs them, and the build command runs
  as root.
- `loaded.yml` is the file of this directory. It is the one of machine0-ubuntu
  without the reboot at its end: a build cannot reboot its builder. When the
  roles or the variables of that file change in machine0-ubuntu, make the
  same change here.
- `build.sh` ends with a cleanup: it empties the machine id and the logs of
  the builder, so a machine made from the image starts with its own.

## The NixOS images

The nix code is that of [machine0-io/nix](https://github.com/machine0-io/nix)
(commit `8b4ab39`), with each profile in the directory of its image:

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

### How each one is built

- `nixos-26-05` needs no NixOS image to start from. Its builder is Ubuntu:
  the install command installs nix, the build command builds
  `result/*.qcow2.gz`, and machine0 imports that file
  (`image.build.output`). The login user is `nix` (`"sshUser": "nix"`). The
  minimum disk of the image comes from the file, so it starts on every size.
- The other four start a builder from `nixos-26-05`, switch it to their
  directory, and machine0 makes a snapshot of the builder. The disk of the
  builder becomes the minimum disk of the image: built on `medium`, they
  start on VMs with a disk of 60 GB or more.
- `nixos-26-05-nvidia` has `"gpu": true`, which marks the image as
  GPU-compatible. Its builder has no GPU: the driver-dependent units are
  skipped there.

### Nightly upgrades

A machine made from one of these images upgrades itself each night from the
public flake `github:machine0-io/nix` (`system.autoUpgrade` in
`nixos-26-05/core/nix.nix`), not from this repository: this repository is
not public, and a machine has no credential for it. A change made only here
is therefore replaced on a machine by its first nightly upgrade. Make the
change in machine0-io/nix too, or point `system.autoUpgrade.flake` at this
repository when it is public.

### Check a change

```bash
nix eval --raw '.#nixosConfigurations.nixos-26-05-loaded.config.system.build.toplevel.drvPath'
```

CI evaluates all five and the disk image of `nixos-26-05` on each pull
request. It builds nothing. A new file must be added to git before the flake
can see it.
