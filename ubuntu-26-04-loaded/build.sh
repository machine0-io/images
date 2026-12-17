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
trap 'rm -rf "$work"' EXIT

mkdir "$work/playbook"
cp -R "$here/loaded.yml" "$here/roles" "$work/playbook/"
chown -R "$LOGIN_USER:" "$work"

# The mise role checks a key with `gpg --dry-run`. On Ubuntu 26.04 that stops
# when the user has no ~/.gnupg, and a dry run does not make one.
install -d -m 700 -o "$LOGIN_USER" -g "$LOGIN_USER" "/home/$LOGIN_USER/.gnupg"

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
