# homelab

Docs and Helm charts for setting up homelab.

See [Ansible](ansible/README.md) for host setup and read-only connectivity checks.

# Install

Run the main installer from the repo root. With no arguments it installs the full
cluster in dependency order. Named components run in the order you list them,
with one KeePass unlock if needed.

```bash
./k0s-cluster/install.sh
./k0s-cluster/install.sh grafana
./k0s-cluster/install.sh restic telegraf grafana
```
