# Setup K0s

- Check if cgroups are enabled
  - `sudo cat /proc/cgroups`
  - If not, refer to node-specific instructions
- [Install k0s](https://docs.k0sproject.io/stable/install)
- Make sure all nodes are running the same version
  - `sudo k0s version`
  - If not, see the [Maintenance](#Maintenance) section

# Controller

- Install controller
  - `sudo k0s install controller --enable-worker --no-taints`
  - `sudo k0s start`

- Config
  - `sudo nano /etc/k0s/k0s.yaml`
    ```yaml
    spec:
      api:
        sans:
        - <controller>.local # Only include on controller
      telemetry:
        enabled: false
    ```
  - `sudo k0s stop & sudo k0s start`

- Generate Kubeconfig
  - `sudo k0s kubeconfig admin`
  - Change the ip address in this file to <controller>.local (in case ip changes)

- Setup secret encryption (controller only)
  - Store a random 32-character ASCII key in the KeePassXC `Root > Justin > Homelab > K0s Creds` entry notes as `k0s secrets kubernetes-encryption-key: <key>`.
    - `openssl rand -hex 16 | pbcopy`
  - Copy the key value from KeePassXC and base64-encode it:
    - `pbpaste | base64 | pbcopy`
  - Create and edit the encryption configuration:
    - `sudo install -d -m 0755 /etc/k0s`
    - `sudo install -m 0600 /dev/null /etc/k0s/encryption-provider.yaml`
    - `sudo nano /etc/k0s/encryption-provider.yaml`
    - Enter this configuration, replacing `<base64-encoded-key>` with the encoded key:
      ```yaml
      apiVersion: apiserver.config.k8s.io/v1
      kind: EncryptionConfiguration
      resources:
      - resources:
        - secrets
        providers:
        - secretbox:
            keys:
            - name: homelab-key-1
              secret: <base64-encoded-key>
        - identity: {}
      ```
    - `sudo chown kube-apiserver /etc/k0s/encryption-provider.yaml`
    - `sudo nano /etc/k0s/k0s.yaml`
    - Add the API server argument under the existing `spec` section:
      ```yaml
      api:
        extraArgs:
          encryption-provider-config: /etc/k0s/encryption-provider.yaml
      ```
    - Restart k0s to apply the config:
      - `sudo k0s stop`
      - `sudo k0s start`

# Workers

- Install worker
  - `ssh <controller>.local`
  - `sudo k0s token create --role=worker --expiry=100h`
  - `ssh <worker>.local`
  - `sudo mkdir /etc/k0s`
  - `sudo touch /etc/k0s/token-file` Copy the token here
  - `sudo chown root:root /etc/k0s/token-file`
  - `sudo chmod 644 /etc/k0s/token-file`
  - `sudo k0s install worker --token-file /etc/k0s/token-file`
  - `sudo k0s start`
  - `sudo k0s status`

- Config
  - `sudo nano /etc/k0s/k0s.yaml`
    ```yaml
    spec:
      telemetry:
        enabled: false
    ```
  - `sudo k0s stop & sudo k0s start`

# Maintenance

- Create `k0sctl` user and key
  - Generate a key pair: `ssh-keygen -t ed25519 -f ~/.ssh/k0s_cluster -C "k0s cluster"`
  - SSH into each node and run:
    ```bash
    sudo useradd -m -s /bin/bash k0s && sudo passwd k0s
    echo "k0s ALL=(ALL) NOPASSWD:ALL" | sudo tee /etc/sudoers.d/k0s
    sudo chmod 0440 /etc/sudoers.d/k0s
    ```
  - Copy the key to all nodes: `ssh-copy-id -i ~/.ssh/k0s_cluster.pub k0s@<node>.local`

- Install `k0sctl`
  - `brew install k0sproject/tap/k0sctl`

- Setup `k0sctl`
  - If the ips have changed you may need to update the config
    - Ping each node: `ping <node.local`
    - Collect the IPs and update the config
      - `address: 10.10.100.1`
  - Update the k0s version in k0sctl.yaml
    - https://github.com/k0sproject/k0s/releases

- Unlock KeePassXC to load the `k0s_cluster` key into the SSH agent before running `k0sctl`.

- Patch the host operating systems, one node at a time (workers before controller):
  - `./k0s-cluster/_cluster/scripts/patch-hosts.sh`
  - Pass a hostname such as `pi2` to patch only that host.

- Backup
  - `k0sctl backup --config ~/<path-to-workspace>/_cluster/k0sctl.yaml`

- Upgrade
  - `./k0s-cluster/_cluster/scripts/upgrade-cluster.sh` runs the backup above and then `k0sctl apply`.
  - To run the apply manually: `k0sctl apply --config ~/<path-to-workspace>/_cluster/k0sctl.yaml`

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
    scp -i ~/.ssh/k0s_cluster admin@pi1.local:config ~/.kube/config
    chmod 600 ~/.kube/config
    ```
