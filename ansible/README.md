# Ansible host management

Run commands from the repository root on the control node.

## What this repository manages

| Workflow | Coverage | Guide |
| --- | --- | --- |
| Host access and configuration | Verify access, reconcile hosts, prepare a new node after manual OS setup | [Host lifecycle](docs/host-lifecycle.md) |
| Host maintenance | Rolling package updates and reboots, with cluster health checks | [Host lifecycle](docs/host-lifecycle.md) |
| Native DNS | Install Technitium, check releases and update the private ASP.NET Core runtime | [DNS lifecycle](docs/dns-lifecycle.md) |
| k0s lifecycle | Controller encryption, bootstrap or join, backup, upgrade, restore, kubeconfig retrieval and renewal | [k0s lifecycle](docs/k0s-lifecycle.md) |

## Before running workflows

1. Load the `k0s_cluster` key into the KeePassXC SSH agent. Run playbooks from an interactive terminal and unlock KeePassXC when prompted.
2. Install the pinned Ansible environment:

   ```bash
   python3 -m venv ansible/.venv
   ansible/.venv/bin/python -m pip install -r ansible/requirements.txt
   ```

3. For k0s operations, install `kubectl` and `k0sctl` with `brew install kubectl k0sproject/tap/k0sctl`.
4. Keep host groups in [inventory.yml](inventory.yml), and host addresses and SSH settings in [k0sctl.yaml](k0sctl.yaml). Keep each `k0sctl_index` aligned with that host's position in `spec.hosts`.
5. For a new physical host, complete the manual OS, network and initial SSH setup in its [Pi](docs/node-pi.md) or [Beelink](docs/node-beelink.md) guide, then continue with [fresh-host setup](docs/host-lifecycle.md#prepare-a-fresh-host).

If `~/.ssh/k0s_cluster.pub` is missing, load the original key into the agent and verify its fingerprint with `ssh-add -l`. If it is the only key listed:

```bash
mkdir -p ~/.ssh
ssh-add -L > ~/.ssh/k0s_cluster.pub
```

If multiple keys are listed, save only the matching line. If the private key is already on disk, derive the public file instead:

```bash
ssh-keygen -y -f ~/.ssh/k0s_cluster > ~/.ssh/k0s_cluster.pub
```
