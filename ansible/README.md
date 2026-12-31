# Ansible host checks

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

## Verify hosts

```bash
./ansible/install.sh playbooks/verify.yml                     # All hosts
./ansible/install.sh playbooks/verify.yml --limit pi2         # One host
./ansible/install.sh playbooks/verify.yml --limit dns_servers # Both Pis
```

Expect `changed=0`, `unreachable=0` and `failed=0` for each host.

## Fresh hosts

1. Image and enable SSH per [Pi](../docs/node-pi.md) or [Beelink](../docs/node-beelink.md).
   Set the inventory hostname and confirm the wired UniFi reservation.
2. Verify the SSH host key fingerprint at the host console before accepting
   it on the control node. Ansible requires a trusted key for the IP address.
3. Install Python 3 and sudo on the host. Follow the [k0s user setup](../docs/k0s.md#maintenance)
   using the IP instead of `.local`. Reuse the existing key pair.
4. Run the check with `--limit <hostname>`.

## Configuration

- `inventory.yml` defines groups. `group_vars/homelab.yml` reads SSH settings
  by hostname from `k0s-cluster/_cluster/k0sctl.yaml`. Keep IPs there only.
- `install.sh` loads the gateway, home domain and timezone from
  `k0s-cluster/cluster-params.sh`.
- Verification uses the SSH agent only. The optional `--with-dns-secrets`
  flag loads DNS credentials through `common/secrets.sh` and `common/keepass.env`.
