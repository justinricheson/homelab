# Beelink EQi12 bootstrap

1. In BIOS, set **Chipset → PCH-IO Configuration → State after G3 → S0 State**
   to restart after power loss.
2. Flash the [Debian netinst image](https://www.debian.org/distrib/netinst)
   to USB. Press **F7**, select the UEFI USB drive and choose Graphical Install.
3. Set hostname `bl1`, domain `justinricheson.com`. Skip the root password
   and create `admin` (UID/GID 1000) with a temporary password.
4. For a fresh disk, choose **Guided – use entire disk → All files in one
   partition**. This erases the selected disk. Select SSH server and standard
   system utilities; deselect the desktop environment and GNOME.

## First wired connection

Ansible checks for an active networkd profile before managing it. From the
local console, confirm the Ethernet device with `ip link`. Create
`/etc/systemd/network/10-eth0.network`:

```ini
[Match]
Name=enp170s0

[Network]
DHCP=ipv4
```

Remove any Wi-Fi stanza and duplicate configuration for this Ethernet device
from `/etc/network/interfaces`. Keep loopback. Enable networkd and reboot:

```bash
sudo systemctl enable systemd-networkd
sudo reboot
```

Check `networkctl status enp170s0` for the profile above and the
    [reserved address](../../k0s-cluster/_cluster/k0sctl.yaml). Confirm external
    DNS works for package downloads, then follow [Ansible fresh-host setup](../README.md#fresh-hosts).
