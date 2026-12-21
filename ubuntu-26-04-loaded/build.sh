#!/usr/bin/env bash
set -euo pipefail

# The roles install the user tools (mise and its runtimes, the agents, the
# shell files) into the home of the user that runs the playbook. The build
# command runs as root, so the playbook runs as the login user of the base
# image, from a copy of the playbook that this user can read (the clone is
# root-only).
LOGIN_USER=ubuntu

here=$(pwd)
work=$(mktemp -d)

# The builder has 1 GB of memory and no swap. The install of the agent CLIs
# (npm ci, about 600 MB at its peak) does not fit beside the playbook, and
# the kernel stops it. The swap file is for the build only: it is removed on
# every exit, so it is not in the image.
swap=/swapfile.build
cleanup() {
  rm -rf "$work"
  swapoff "$swap" 2> /dev/null || true
  rm -f "$swap"
}
trap cleanup EXIT

fallocate -l 2G "$swap"
chmod 600 "$swap"
mkswap "$swap" > /dev/null
swapon "$swap"

mkdir "$work/playbook"
cp -R "$here/loaded.yml" "$here/roles" "$work/playbook/"
chown -R "$LOGIN_USER:" "$work"

cd "$work/playbook"
sudo -u "$LOGIN_USER" -H ansible-playbook \
  --connection=local --inventory localhost, \
  --extra-vars "ansible_user=$LOGIN_USER" \
  loaded.yml

# What the playbook run left behind and no machine needs.
rm -rf "/home/$LOGIN_USER/.ansible"

# The machine id and the logs of the builder do not belong in the image. With
# an empty machine id, each machine makes its own before its journal starts.
# With the id of the builder, the provider replaces it late in the first boot,
# and the journal of that boot lands where journalctl does not look.
# syslog stays stopped until the builder is gone, so the logs stay empty.
systemctl stop rsyslog.service syslog.socket
truncate -s 0 /etc/machine-id
rm -rf /var/log/journal/*
find /var/log -type f \( -name '*.gz' -o -name '*.[0-9]' \) -delete
find /var/log -type f -exec truncate -s 0 {} +
