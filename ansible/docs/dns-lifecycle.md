# Native DNS lifecycle

Run from the repository root after [control node setup](../README.md#before-running-workflows).

## Install, configure and cluster

Review the [pinned releases, DNS settings and cluster domain](../roles/technitium/defaults/main.yml). The cluster domain cannot be changed after initialization; joining makes pi1’s shared settings authoritative on pi2.

Preview the complete workflow, then apply it from an interactive terminal. KeePassXC is unlocked when credentials are needed.

```bash
./ansible/install.sh playbooks/dns-install.yml --check
./ansible/install.sh playbooks/dns-install.yml
```

The workflow installs both resolvers, applies DNS settings and home records, then forms and verifies the cluster. Individual [install](../playbooks/dns.yml), [configuration](../playbooks/dns-config.yml) and [cluster](../playbooks/dns-cluster.yml) playbooks remain available for targeted operations.

## Update

1. Run the [installation preview](#install). Compare the pinned versions with the published releases and review release notes.
2. Update the relevant version and checksum together in [the role defaults](../roles/technitium/defaults/main.yml). The Technitium portable download follows the latest release; a changed archive requires a new verified pin.
3. Preview again, then apply during a maintenance window. The [playbook](../playbooks/dns.yml) services pi2 before pi1. Each resolver may briefly stop during its update.

   ```bash
   ./ansible/install.sh playbooks/dns.yml
   ```

The application and runtime live under `/opt/technitium`; local state lives in `/var/lib/technitium`.
