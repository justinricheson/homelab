# K0s Secrets

1Password is the source of truth for secrets. Scripts inject runtime secrets in Kubernetes. Store values in 1Password as plaintext, component code derives any format required at runtime.

## 1Password

- Vault: `Homelab`
- Item: `K0s Cluster login`
- Shared credentials use the item's `username` and `password` fields.
- Component-specific credentials use named custom fields mapped in the component code.
