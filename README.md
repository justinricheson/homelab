# homelab

Docs and Helm charts for setting up homelab.

For a fresh host, start with the [Pi](ansible/docs/node-pi.md) or
[Beelink](ansible/docs/node-beelink.md) guide, then
[configure it with Ansible](ansible/README.md#fresh-hosts) before
[installing k0s](ansible/docs/k0s.md).

Use [rolling OS maintenance](ansible/README.md#rolling-os-maintenance) to patch hosts.

# Install

Run the main installer from the repo root against an existing k0s cluster.
With no arguments it installs all components in dependency order. Named components run in the order you list them,
with one KeePass unlock if needed.

```bash
./k0s-cluster/install.sh
./k0s-cluster/install.sh grafana
./k0s-cluster/install.sh restic telegraf grafana
```
