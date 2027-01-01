# homelab

Docs and Helm charts for setting up the homelab.

## Repository guide

- [Ansible](ansible/README.md) manages host access and configuration, rolling maintenance, and the k0s lifecycle.
- [k0s-cluster](k0s-cluster/README.md) installs Kubernetes applications and cluster components.
- [NAS](nas/) contains NAS maintenance and recovery scripts.

## Fresh hosts

Start with the manual [Pi](ansible/docs/node-pi.md) or [Beelink](ansible/docs/node-beelink.md) setup guide, then follow the [Ansible host lifecycle](ansible/docs/host-lifecycle.md#prepare-a-fresh-host) and [k0s lifecycle](ansible/docs/k0s-lifecycle.md) guides.
