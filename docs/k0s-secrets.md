# K0s Secrets

KeePassXC is the source of truth for cluster and NAS credentials. Provisioning scripts read the `k0s secrets key: value` lines from the entry notes and inject the required values at runtime. Keep credentials in KeePassXC as plaintext; component code derives any format required by a service.

## KeePassXC

- Database: `~/Documents/misc/personal.kdbx` by default; set `K0S_KEEPASS_DB` if it is elsewhere.
- Entry: `Root > Justin > Homelab > K0s Creds`.
- Put each script-managed value in the notes as `k0s secrets field-name: plaintext-value`.
- Run the root installer to unlock the database once for the deployment. A component installer can also be run by itself and will unlock the database for that run.
