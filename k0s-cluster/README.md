# Kubernetes cluster components

Run the installer from the repository root against an existing k0s cluster. With no arguments it installs all components in dependency order. Named components run in the order listed, with one KeePass unlock if needed.

```bash
./k0s-cluster/install.sh
./k0s-cluster/install.sh grafana
./k0s-cluster/install.sh restic telegraf grafana
```
