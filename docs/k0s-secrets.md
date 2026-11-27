# K0s Secrets

1Password is the source of truth for secrets. Scripts inject runtime secrets in Kubernetes. Store values in 1Password as plaintext, component code derives any format required at runtime.

## 1Password

- Vault: `Homelab`
- Item: `K0s Creds`
- Shared credentials use the item's `common-username` and `common-password` fields.
- Component-specific credentials use named custom fields mapped in the component code.
- Before running an installer, open and unlock the 1Password desktop app.
- Enable **Integrate with 1Password CLI** in **Settings > Developer**.
- Keep 1Password in the menu bar; restart the app after changing these settings.
