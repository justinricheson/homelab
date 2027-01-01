#!/usr/bin/env bash
# Run the requested playbook from the Ansible directory.
set -eo pipefail
cd "$(dirname "$0")"

if [[ ! -x .venv/bin/ansible-playbook ]]; then
  echo "Set up the Ansible virtual environment first (see ansible/README.md)." >&2
  exit 1
fi

source ../k0s-cluster/cluster-params.sh
export IP_GATEWAY IP_DNS IP_PROXY IP_MQTT IP_SYNCTHING DOMAIN_HOME TIMEZONE
export ANSIBLE_CONFIG="$PWD/ansible.cfg"

# Ansible detaches workers from /dev/tty. Keep the terminal path, never the password.
unset KEEPASS_TTY
if [[ -t 0 ]]; then
  KEEPASS_TTY="$(tty)"
  export KEEPASS_TTY
fi

exec .venv/bin/ansible-playbook "$@"
