# k0s lifecycle

Run commands from the repository root on the control node. Install `kubectl` and `k0sctl` (`brew install kubectl k0sproject/tap/k0sctl` on macOS), and load `k0s_cluster` into the KeePassXC SSH agent.

## Bootstrap or join

1. Confirm [inventory.yml](../inventory.yml) and [k0sctl.yaml](../k0sctl.yaml) include the complete target cluster. Complete [fresh-host setup](host-lifecycle.md#prepare-a-fresh-host) for each new node.
2. Unlock KeePassXC. Use the original `kubernetes-encryption-key` for an existing cluster. For a new cluster only, save a random 32-character ASCII key in the Homelab notes as `k0s secrets kubernetes-encryption-key: <key>`.
3. Preview and apply the full inventory. Do not pass `--limit`. Both runs prompt for KeePassXC to prepare or verify controller encryption.

   ```bash
   ./ansible/install.sh playbooks/bootstrap.yml --check
   ./ansible/install.sh playbooks/bootstrap.yml
   ```

4. Retrieve and verify the admin kubeconfig as described below.

## Verify or prepare controller encryption separately

Run the first command to compare the provider with KeePassXC. Run the second to provision it independently of bootstrap.

```bash
./ansible/install.sh playbooks/k0s.yml --check
./ansible/install.sh playbooks/k0s.yml
```

## Back up and upgrade

Create a private cluster backup on the control node. Record the controller API IP with the backup and store the archive securely:

```bash
./ansible/install.sh playbooks/backup.yml
```

To upgrade, pin the desired k0s release in [k0sctl.yaml](../k0sctl.yaml), then preview and apply. The live upgrade creates and verifies a private backup first:

```bash
./ansible/install.sh playbooks/upgrade.yml --check
./ansible/install.sh playbooks/upgrade.yml
```

## Restore

Use fresh, configured hosts, the original controller API IP, the original encryption key for that backup, and an absolute archive path. The playbook requires the complete inventory and refuses hosts with existing k0s state:

```bash
./ansible/install.sh playbooks/restore.yml \
  -e original_api_ip=10.10.100.1 \
  -e restore_from=/absolute/path/to/backup.tar.gz
```

## Retrieve or renew kubeconfig

Retrieve the admin kubeconfig and verify cluster access before use:

```bash
./ansible/install.sh playbooks/kubeconfig.yml
export KUBECONFIG="$HOME/.kube/homelab"
kubectl get --raw=/readyz
kubectl get nodes
```

Renew the admin client certificate before expiry. Ansible validates API access before replacing the kubeconfig:

```bash
./ansible/install.sh playbooks/kubeconfig.yml -e renew=true
```
