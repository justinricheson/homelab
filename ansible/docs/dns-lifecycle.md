# Native DNS

1. Complete [control node setup](../README.md#before-running-workflows) and make sure `dig` is available.
2. Review the [forwarders, blocklists and home records](../roles/unbound/defaults/main.yml).
3. Preview from the repository root:

   ```bash
   ./ansible/install.sh playbooks/dns-install.yml --check
   ```

4. Apply during a maintenance window. Allow for a brief interruption on each Pi, starting with pi2.

   ```bash
   ./ansible/install.sh playbooks/dns-install.yml
   ```

5. Confirm both hosts finished without failures. Repeat the preview and verify `changed=0`.

## Verify DNS

Run from the control node. Use `--limit` to test one resolver or `--tags local` when internet access is unavailable.

```bash
./ansible/install.sh playbooks/dns-verify.yml
./ansible/install.sh playbooks/dns-verify.yml --limit pi2
./ansible/install.sh playbooks/dns-verify.yml --tags local
```
