# Raspberry Pi 5 bootstrap

1. [Flash an SD card](https://www.raspberrypi.com/software/) with Raspberry Pi OS.
   Set the inventory hostname (`pi1` or `pi2`), create `admin` (UID/GID 1000),
   enable SSH and install the existing `k0s_cluster.pub` key.
2. Connect Ethernet. Confirm NetworkManager uses DHCP on `eth0` and UniFi
    assigns the [reserved address](../../k0s-cluster/_cluster/k0sctl.yaml).
3. Boot from the SD card. Confirm the target with `lsblk` before cloning:
   **the clone overwrites the target NVMe**.

   ```bash
   git clone https://github.com/geerlingguy/rpi-clone.git
   sudo cp rpi-clone/rpi-clone rpi-clone/rpi-clone-setup /usr/local/sbin/
   sudo rpi-clone /dev/nvme0n1
   ```

   Leave the optional filesystem label blank. Shut down, remove the SD card,
   boot from NVMe and verify the root device with `findmnt /`.

   ```bash
   sudo rm /usr/local/sbin/rpi-clone /usr/local/sbin/rpi-clone-setup
   ```

4. Use `sudo raspi-config` for the WLAN country and any local autologin settings.
5. Continue with [Ansible fresh-host setup](../README.md#fresh-hosts).
   If Ansible stages memory cgroup flags, reboot before installing k0s.
