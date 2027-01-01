# Ansible host management

`playbooks/verify.yml` checks SSH access, Python, hostname, architecture and
passwordless sudo on pi1, pi2 and bl1. It connects by IP and makes no host
configuration changes. It works without Kubernetes or internal DNS.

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

```bash
./ansible/install.sh playbooks/verify.yml                     # All hosts
./ansible/install.sh playbooks/verify.yml --limit pi2         # One host
./ansible/install.sh playbooks/verify.yml --limit dns_servers # Both Pis
```

Expect `changed=0`, `unreachable=0` and `failed=0` for each host.

## Configure hosts

`configure.yml` requires SSH keys for `admin` and locks its local password,
including console password login. It tests fresh key logins and passwordless
sudo for `k0s` and `admin` before and after changing access. Keep an existing
session open during the first apply. KeePass `user-01` stays separate.

Preview all hosts, then apply to **one host at a time** (pi2, bl1, pi1):

```bash
./ansible/install.sh playbooks/configure.yml --check
./ansible/install.sh playbooks/configure.yml --limit pi2
./ansible/install.sh playbooks/verify.yml --limit pi2
./ansible/install.sh playbooks/configure.yml --check --limit pi2
```

Check node readiness, workloads and Longhorn health before moving on. The
second preview should report no changes. This playbook does not upgrade
packages, reboot, cycle active links or install k0s.

- **Common:** admin and k0s accounts, cluster SSH key, sudo, hostname, time,
  SSH, mDNS, iSCSI, NFS and CIFS. Journal limits: 30 days, 512 MiB on disk,
  128 MiB in RAM. Existing storage mode is preserved.
- **Pis:** active NetworkManager wired profile, DHCP with bootstrap DNS,
  and memory cgroups in `/boot/firmware/cmdline.txt`.
- **Beelink:** networkd wired DHCP, resolved bootstrap DNS alongside DHCP
  and verbose GRUB boot.

Use a maintenance window for pending network, journal or boot changes.
After reboot, verify DNS, time sync and the `memory` controller in
`/sys/fs/cgroup/cgroup.controllers`.

## Fresh hosts

1. Follow the [Pi](docs/node-pi.md) or [Beelink](docs/node-beelink.md)
   guide through first boot and wired DHCP.
2. Verify the SSH host key fingerprint at the console before trusting the
   host's IP on the control node. `configure.yml` installs Python and
   `python3-apt` if missing. OS upgrades are handled separately by maintenance.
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
   to activate staged settings, then continue with [k0s setup](../docs/k0s.md).

## Configuration

- `inventory.yml` defines groups. `group_vars/homelab.yml` reads SSH settings
  by hostname from `k0s-cluster/_cluster/k0sctl.yaml`. Keep IPs there only.
- `install.sh` loads the gateway, home domain and timezone from
  `k0s-cluster/cluster-params.sh`.
- Verification uses the SSH agent only. The optional `--with-dns-secrets`
  flag loads DNS credentials through `common/secrets.sh` and `common/keepass.env`.
