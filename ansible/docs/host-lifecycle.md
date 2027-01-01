# Host lifecycle

Run commands from the repository root on the control node.

## Verify host access

This checks identity, SSH, sudo and host prerequisites without changing host configuration. Use `--limit` for one host or inventory group:

```bash
./ansible/install.sh playbooks/verify.yml
./ansible/install.sh playbooks/verify.yml --limit pi2
./ansible/install.sh playbooks/verify.yml --limit dns_servers
```

## Configure or reconcile hosts

Preview first, then configure **one host at a time** in maintenance order (bl1 → pi2 → pi1). This manages host prerequisites and access policy; it does not install k0s or join a node to the cluster.

```bash
./ansible/install.sh playbooks/configure.yml --check
./ansible/install.sh playbooks/configure.yml --limit bl1
./ansible/install.sh playbooks/verify.yml --limit bl1
./ansible/install.sh playbooks/configure.yml --check --limit bl1
```

Keep an SSH session open during the first apply. The playbook makes `admin` key-only and disables password login, including at the console. Reboot later if the playbook reports settings pending activation.

## Prepare a fresh host

Ansible cannot install the host operating system, configure firmware, set up the first wired connection, verify the physical host key, or establish initial SSH access. Complete those manual steps in the [Pi](node-pi.md) or [Beelink](node-beelink.md) guide first.

Verify the host key fingerprint at the console before trusting the host. Add the control node's public key for `admin` during imaging, or use `ssh-copy-id` after first boot:

```bash
ssh-copy-id -i ~/.ssh/k0s_cluster.pub admin@<reserved-ip>
ssh -o BatchMode=yes -o IdentitiesOnly=yes \
  -i ~/.ssh/k0s_cluster.pub admin@<reserved-ip> id -un
```

Add the host to [inventory.yml](../inventory.yml) and [k0sctl.yaml](../k0sctl.yaml), keeping `k0sctl_index` aligned with its position in `spec.hosts`. Then configure and verify it:

```bash
./ansible/install.sh playbooks/configure.yml \
  --limit <inventory-host> -e ansible_user=admin -K
./ansible/install.sh playbooks/verify.yml --limit <inventory-host>
```

Omit `-K` when sudo is already passwordless. Host configuration prepares the node; use the [k0s bootstrap workflow](k0s-lifecycle.md#bootstrap-or-join) to install or join it.

## Patch and reboot hosts

The rolling playbook drains and checks the cluster while maintaining hosts in bl1 → pi2 → pi1 order. Use a maintenance window; single-replica workloads may be briefly unavailable, and the Kubernetes API is unavailable while pi1 reboots.

```bash
./ansible/install.sh playbooks/patch.yml --check
./ansible/install.sh playbooks/patch.yml --limit bl1
./ansible/install.sh playbooks/patch.yml
```

Force the rolling reboot even when no package updates are pending:

```bash
./ansible/install.sh playbooks/patch.yml -e force_reboot=true
```

If maintenance stops before all hosts complete, verify cluster health, uncordon any host that remains cordoned, then preview and resume with the remaining hosts:

```bash
./ansible/install.sh playbooks/patch.yml --check
./ansible/install.sh playbooks/patch.yml --limit pi2,pi1
```
