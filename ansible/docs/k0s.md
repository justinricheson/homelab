# k0s

Run from the repository root on the control node. Install `k0sctl`
(`brew install k0sproject/tap/k0sctl` on macOS).

## Bootstrap or restore

1. Complete [host setup](../README.md#fresh-hosts) on each node.
   Confirm [k0sctl.yaml](../k0sctl.yaml) matches the target hosts.
2. Unlock KeePassXC and load the cluster SSH key. For an existing cluster or
   backup, use the original `kubernetes-encryption-key` from the Homelab notes.
   For a new cluster only, save a random 32-character ASCII key in the notes
   as `k0s secrets kubernetes-encryption-key: <key>`.
3. Prepare the controller before starting k0s:

   ```bash
   ./ansible/install.sh --with-k0s-secrets playbooks/k0s.yml --check
   ./ansible/install.sh --with-k0s-secrets playbooks/k0s.yml
   ```

4. On fresh hosts, choose **one**:

   ```bash
   # New cluster
   k0sctl apply --config ansible/k0sctl.yaml

   # Restore a backup at the original API address
   k0sctl apply --config ansible/k0sctl.yaml --restore-from /path/to/backup.tar.gz
   ```

5. Retrieve the kubeconfig and verify the cluster:

   ```bash
   umask 077
   mkdir -p ~/.kube
   export KUBECONFIG="$HOME/.kube/homelab"
   k0sctl kubeconfig --config ansible/k0sctl.yaml > "$KUBECONFIG"
   kubectl get --raw=/readyz
   kubectl get nodes
   ```

6. Confirm the API returns `ok` and all nodes are `Ready`.

## Maintenance

- [Verify access](../README.md#verify-hosts) before maintenance.

- Unlock KeePassXC to load the `k0s_cluster` key into the SSH agent before running `k0sctl`.

- [Patch host operating systems with Ansible](../README.md#rolling-os-maintenance).

- Backup
  - `k0sctl backup --config ansible/k0sctl.yaml --output "ansible/k0s_backup_$(date +%Y%m%d-%H%M%S).tar.gz"`

- Upgrade
  - Pin the [release](https://github.com/k0sproject/k0s/releases) in [k0sctl.yaml](../k0sctl.yaml).
  - Preview: `./ansible/install.sh playbooks/upgrade.yml --check`
  - Back up and apply: `./ansible/install.sh playbooks/upgrade.yml`

- Rotate Certificate
  - K0s client certificates are [valid for 1 year](https://docs.k0sproject.io/v1.34.4+k0s.0/user-management/)
  - Regenerate the certificate
    ```bash
    umask 077
    sudo k0s kubeconfig create kubernetes-admin \
      --groups system:masters \
      --certificate-expires-after 8760h > ~/config
    ```
  - Copy the new config
    ```bash
    scp -i ~/.ssh/k0s_cluster.pub admin@pi1.local:config ~/.kube/homelab
    chmod 600 ~/.kube/homelab
    export KUBECONFIG="$HOME/.kube/homelab"
    ```
