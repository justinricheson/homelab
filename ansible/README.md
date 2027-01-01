# Ansible host management

## Setup

On the **control node** (the machine running Ansible), load the `k0s_cluster`
key into the KeePassXC SSH agent. From the repository root, run:

```bash
python3 -m venv ansible/.venv
ansible/.venv/bin/python -m pip install -r ansible/requirements.txt
```

### Recover a missing public key

Unlock KeePassXC and load the original SSH key into the agent. Match its
fingerprint with the one in KeePassXC using `ssh-add -l`. If it is the
**only** key listed, recreate the public file on the control node:

```bash
mkdir -p ~/.ssh
ssh-add -L > ~/.ssh/k0s_cluster.pub
```

If the agent lists multiple keys, save only the matching line from `ssh-add -L`.
If you already restored the private key to disk, use this instead:

```bash
ssh-keygen -y -f ~/.ssh/k0s_cluster > ~/.ssh/k0s_cluster.pub
```

Both methods recover the same public key. Existing hosts already trust it.

## Verify hosts

Verify access by IP without changing host configuration.

```bash
./ansible/install.sh playbooks/verify.yml                     # All hosts
./ansible/install.sh playbooks/verify.yml --limit pi2         # One host
./ansible/install.sh playbooks/verify.yml --limit dns_servers # Both Pis
```

Expect `changed=0`, `unreachable=0` and `failed=0` for each host.

## Configure hosts

Keep an SSH session open during the first apply. Afterward, `admin` requires
an SSH key. Password login is disabled, including at the console.

Preview all hosts, then apply to **one host at a time** (bl1 → pi2 → pi1):

```bash
./ansible/install.sh playbooks/configure.yml --check
./ansible/install.sh playbooks/configure.yml --limit bl1
./ansible/install.sh playbooks/verify.yml --limit bl1
./ansible/install.sh playbooks/configure.yml --check --limit bl1
```

Confirm the cluster is healthy and the second preview reports no changes
before moving on. Schedule any required reboot for a maintenance window.

## Rolling OS maintenance

Run from the repo root with `kubectl` pointed at the homelab and `dig` installed.
Use a maintenance window. Draining deletes `emptyDir` data and can evict
unmanaged pods. Single replicas (including DNS) can briefly go offline.
The Kubernetes API is unavailable while pi1 reboots.

```bash
./ansible/install.sh playbooks/patch.yml --check     # Preview using cached APT indexes
./ansible/install.sh playbooks/patch.yml --limit bl1 # Service one host
./ansible/install.sh playbooks/patch.yml             # bl1 → pi2 → pi1
```

Maintenance stops if a health check fails. Add `-e force_reboot=true` to
reboot even when no updates are pending. Run k0s upgrades separately.

### Recovery

1. Confirm the affected host is healthy and Ready: `kubectl get nodes`.
2. If still cordoned, run `kubectl uncordon <host>`.
3. Wait for workloads and Longhorn volumes to recover.
4. Preview: `./ansible/install.sh playbooks/patch.yml --check`.
5. Resume with the unfinished hosts, e.g. `./ansible/install.sh playbooks/patch.yml --limit pi2,pi1`.

## Fresh hosts

1. Follow the [Pi](docs/node-pi.md) or [Beelink](docs/node-beelink.md)
   guide through first boot and wired DHCP.
2. Verify the SSH host key fingerprint at the console before trusting the
   host's IP on the control node.
3. Install `~/.ssh/k0s_cluster.pub` for `admin` during imaging. If the fresh
   host accepts password login instead, run this from the control node
   (pi2 shown). Verify the fingerprint before accepting the first connection.

   ```bash
   ssh-copy-id -i ~/.ssh/k0s_cluster.pub admin@10.10.100.2
   ```

   Confirm key-only access before provisioning:

   ```bash
   ssh -o BatchMode=yes -o IdentitiesOnly=yes -i ~/.ssh/k0s_cluster.pub admin@10.10.100.2 id -un
   ```

4. Bootstrap the `k0s` account through `admin` (omit `-K` for passwordless sudo):

   ```bash
   ./ansible/install.sh playbooks/configure.yml --limit pi2 -e ansible_user=admin -K
   ```

5. [Verify access](#verify-hosts) as the default `k0s` user. Reboot if needed
   to activate staged settings, then continue with [k0s setup](docs/k0s.md).

## Configuration

- Manage host groups in [inventory.yml](inventory.yml).
- Keep host IPs and SSH settings in [k0sctl.yaml](k0sctl.yaml). Match each
  `k0sctl_index` in the inventory to its zero-based position in `spec.hosts`.
- Edit shared settings in [cluster-params.sh](../k0s-cluster/cluster-params.sh).
- Use `--with-dns-secrets` before the playbook name for DNS credentials.
