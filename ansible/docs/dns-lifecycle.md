# Native DNS lifecycle

Run from the repository root after [control node setup](../README.md#before-running-workflows). Install `dig` and verify both Pis are reachable.

## Install

1. Preview the [pinned releases](../roles/technitium/defaults/main.yml) and proposed changes:

   ```bash
   ./ansible/install.sh playbooks/dns.yml --check
   ```

2. Run from an interactive terminal. If either Pi needs initial credentials, unlock KeePassXC once when prompted. The initial local `admin` password comes from `user-01-password`.

   ```bash
   ./ansible/install.sh playbooks/dns.yml
   ```

3. Confirm pi2 and pi1 both passed. Verify again after the next [rolling reboot](host-lifecycle.md#patch-and-reboot-hosts).

   ```bash
   dig @10.10.100.2 example.org A
   dig @10.10.100.2 example.org A +tcp
   dig @10.10.100.1 example.org A
   dig @10.10.100.1 example.org A +tcp
   ```

   Expect `NOERROR` with an answer over both transports. The management UI listens only on `127.0.0.1:5380` on each Pi.

## Update

1. Run the preview above. Compare the pinned versions with the published releases and review release notes.
2. Update the relevant version and checksum together in [the role defaults](../roles/technitium/defaults/main.yml). The Technitium portable download follows the latest release; a changed archive requires a new verified pin.
3. Preview again, then apply during a maintenance window. The [playbook](../playbooks/dns.yml) services pi2 before pi1. Each resolver may briefly stop during its update.

   ```bash
   ./ansible/install.sh playbooks/dns.yml
   ```

4. Verify both resolvers as above. The application and runtime live under `/opt/technitium`; local state lives in `/var/lib/technitium`.
