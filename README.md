# pi5-bootc-k3s

A small k3s cluster on Raspberry Pi 5, built as one [bootc](https://bootc-dev.github.io/bootc/) image. The Pis boot from USB SSDs, without SD cards, and can use Wi-Fi.

> **Status: experimental.** Tested on one Raspberry Pi 5 with a USB SSD and Wi-Fi, including rejected updates. Two Pis together and repeated cold boots are not tested yet. The AlmaLinux base image is experimental too.

## How it works

- [`Containerfile`](Containerfile) adds Wi-Fi support and k3s to AlmaLinux's Raspberry Pi bootc image. The Pi firmware loads the kernel directly, so USB boot doesn't depend on U-Boot.
- [`rootfs/`](rootfs) holds the files copied into the image. Both Pis use the same image.
- Node role, Wi-Fi password and k3s token live only in `/etc` on each Pi. **Never commit them or build them into the image.**
- Updates use a trial boot: the Pi starts the new version once. A health check then keeps it or reboots into the old one.

## First install

Use a spare SSD, a 5V/5A power supply and Ethernet.

1. Download the `gpt-10` image from the [AlmaLinux releases](https://github.com/AlmaLinux/bootc-images-rpi/releases) and flash it to the SSD.
2. On the SSD's boot partition, add your SSH public key to `user-data` and replace the default password hash.
   Also add this line to `config-bootc-common.txt`. Without it, the Pi may refuse to boot from USB on a 3A power supply.

   ```ini
   usb_max_current_enable=1
   ```

3. Boot the Pi without an SD card and connect as `almalinux`.
4. Turn on trial boots before the first switch. Check that `rpi-bootc-bootloader help` lists `tryreboot`.

   ```bash
   sudo mkdir -p /etc/rpi-bootc-bootloader
   echo TRYBOOT=1 | sudo tee /etc/rpi-bootc-bootloader/tryboot.conf
   ```

5. Switch to a published version of this image.

   ```bash
   sudo bootc switch ghcr.io/notniknot/pi5-bootc-k3s:<version>
   ```

   The boot script in the stock image can't handle this image's kernel arguments. Fix it temporarily for this one switch. Later versions already contain the fix.

   ```bash
   sudo bootc usr-overlay
   sudo sed -i 's#ostree=\\(\[^ \]\*\\)/#ostree=\\([^ ]*\\).*/#' /usr/bin/rpi-bootc-bootloader
   ```

   Then start the trial boot with `sudo rpi-bootc-bootloader tryreboot`. The [health check](#health-check) keeps the new version if the network works.

6. Add the Wi-Fi connection. This prompts for the password, so it stays out of your shell history.

   ```bash
   sudo nmcli --ask device wifi connect "<ssid>"
   ```

7. Copy [`examples/server-config.yaml`](examples/server-config.yaml) or [`examples/agent-config.yaml`](examples/agent-config.yaml) to `/etc/rancher/k3s/config.yaml`, fill it in and set its mode to `0600`.
8. Start the matching service: `sudo systemctl enable --now k3s` on the server or `sudo systemctl enable --now k3s-agent` on the agent.

## Publish a version

Pull requests and pushes to `main` only build the image. Pushing a tag such as `v0.1.0` also publishes it to GHCR. A new GHCR package starts private, so make it public once in its settings, or log in to the registry on each Pi.

Renovate proposes base image and k3s updates once its GitHub app is enabled for this repository.

## Update a Pi

Update one Pi at a time. For OS updates, start with the agent. For k3s minor versions, start with the server, because agents must not be newer than the server.

1. Stage the new version: `sudo bootc switch ghcr.io/notniknot/pi5-bootc-k3s:<version>`
2. Start the trial boot: `sudo rpi-bootc-bootloader tryreboot`
3. Wait for the health check, then see which version is running: `sudo bootc status`
4. Run the smoke test from your computer: `./scripts/smoke-test.sh <kubectl-context>`

### Health check

During a trial boot, `trial-boot-check` decides whether to keep the new version. It needs three passes in a row of these checks:

- Wi-Fi is connected, if the Pi has a saved Wi-Fi connection.
- The default gateway answers a ping.
- The k3s service is running and its node is Ready in this boot, if k3s is enabled on the Pi.

If they pass, the new version becomes the default. If they don't within 10 minutes, the Pi reboots into the old version. To see why, run `sudo journalctl -u trial-boot-check -b -1` after the reboot.

| Failure | Result |
|---|---|
| Wi-Fi, network or k3s doesn't come up | Reboots after 10 minutes |
| Kernel crash, or the root disk can't be mounted | Reboots by itself |
| Kernel or systemd hangs | The hardware watchdog resets the Pi |
| Hang before Linux starts the watchdog | Power cycle the Pi yourself |

The smoke test runs after the health check has already kept the new version. If it finds a problem, switch back by staging the previous version.

Test the fallback on your hardware before relying on it, for example with an image that turns Wi-Fi off.

**Going back doesn't undo data changes.** Both versions share `/var`, including the k3s database. Before updating k3s on the server, stop k3s and back up `/var/lib/rancher/k3s/server/db` and `/var/lib/rancher/k3s/server/token`.

## Limits

- One server means no high availability: if it's down, so is the cluster API.
- Pi firmware updates aren't fully covered by bootc and may need manual steps.
- CI can't test USB boot, trial boots or Wi-Fi. Those need a real Pi.
