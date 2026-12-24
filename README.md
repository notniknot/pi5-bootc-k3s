# pi5-bootc-k3s

A small k3s cluster on Raspberry Pi 5, built as one [bootc](https://bootc-dev.github.io/bootc/) image. The Pis boot from USB SSDs, without SD cards, and can use Wi-Fi.

> **Status: experimental.** The image builds, and its k3s passes the smoke test as two containers. It has not been booted on a Raspberry Pi yet. The AlmaLinux base image is experimental too.

## How it works

- [`Containerfile`](Containerfile) adds Wi-Fi support and k3s to AlmaLinux's Raspberry Pi bootc image. The Pi firmware loads the kernel directly, so USB boot doesn't depend on U-Boot.
- [`rootfs/`](rootfs) holds the files copied into the image. Both Pis use the same image.
- Node role, Wi-Fi password and k3s token live only in `/etc` on each Pi. **Never commit them or build them into the image.**
- Updates use a trial boot: the Pi starts the new version once, and the next reboot returns to the old one unless you confirm it.

## First install

Use a spare SSD, a 5V/5A power supply and Ethernet.

1. Download the `gpt-10` image from the [AlmaLinux releases](https://github.com/AlmaLinux/bootc-images-rpi/releases) and flash it to the SSD.
2. On the SSD's boot partition, add your SSH public key to `user-data` and replace the default password hash.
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

   Then start the trial boot with `sudo rpi-bootc-bootloader tryreboot`. If the Pi comes up, keep the new version with `sudo rpi-bootc-bootloader sync`.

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
3. Run the smoke test from your computer: `./scripts/smoke-test.sh <kubectl-context>`
4. If it passes, keep the new version: `sudo rpi-bootc-bootloader sync`

To go back, reboot or power cycle the Pi before step 4.

**Going back doesn't undo data changes.** Both versions share `/var`, including the k3s database. Before updating k3s on the server, stop k3s and back up `/var/lib/rancher/k3s/server/db` and `/var/lib/rancher/k3s/server/token`.

## Limits

- One server means no high availability: if it's down, so is the cluster API.
- Pi firmware updates aren't fully covered by bootc and may need manual steps.
- CI can't test USB boot, trial boots or Wi-Fi. Those need a real Pi.
