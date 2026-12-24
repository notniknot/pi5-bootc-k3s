# pi5-bootc-k3s

A small k3s cluster on Raspberry Pi 5, built as one [bootc](https://bootc-dev.github.io/bootc/) image. The Pis boot from USB SSDs, without SD cards, and use Wi-Fi.

- Both Pis run the same image: AlmaLinux with the Raspberry Pi kernel, Wi-Fi and k3s.
- A new version is only kept if the Pi is healthy on it. Otherwise the Pi returns to the old one by itself.
- Hostname, Wi-Fi password and k3s token exist only on each Pi. **Never commit them or build them into the image.**

> **Experimental**, as is the AlmaLinux base image. Tested on one Raspberry Pi 5; two Pis together are not tested yet.

## Install a Pi

You need a Mac with podman (rootful machine), an SSH key and a USB SSD.

1. Connect the SSD to the Mac and install the image. This erases the SSD.

   ```bash
   scripts/flash.sh pi-server --server               # first Pi, starts the cluster
   scripts/flash.sh pi-worker-1 --join <server-ip>   # every other Pi
   ```

   In your router, give the server a fixed IP address before others join.
2. Connect the SSD to the Pi, without an SD card, and turn it on. After about two minutes, the Pi is part of the cluster. `ssh pi@<hostname>` works too. If the name isn't found, use the IP address shown in your router.
3. For `kubectl` on your computer, copy `/etc/rancher/k3s/k3s.yaml` from the server and replace `127.0.0.1` with its address. **This file gives full access to the cluster.**

To reinstall a worker under the same name, first run `kubectl delete node <name>`. Otherwise the server refuses it.

## Update

1. Merge a Renovate pull request, or change a version in the [`Containerfile`](Containerfile).
2. Push a tag such as `v0.2.0`. CI publishes the image to GHCR.
3. On one Pi at a time:

   ```bash
   sudo bootc switch --apply ghcr.io/notniknot/pi5-bootc-k3s:<version>
   ```

   The Pi restarts into the new version as a trial. If you leave out `--apply`, the next reboot does the same. Don't cut the power instead, or the Pi stays on the old version.

4. After a few minutes, check that `sudo bootc status` shows the new version, then run `scripts/smoke-test.sh <kubectl-context>` from your computer.

Update the agent first for OS changes, but the server first for k3s minor versions, because agents must not be newer than the server.

**Going back doesn't undo data changes.** Both versions share `/var`, including the k3s database. Before a k3s update on the server, stop k3s and back up `/var/lib/rancher/k3s/server/db` and `/var/lib/rancher/k3s/server/token`.

## When an update fails

| Failure | Result |
|---|---|
| Wi-Fi, gateway or k3s isn't healthy within 10 minutes | Returns to the old version |
| Kernel crash, hang or missing root disk | Reboots into the old version |
| Hang before Linux starts | Power cycle the Pi yourself |
| The smoke test finds a problem later | Switch to the previous version |

To see why a version was rejected: `sudo journalctl -u trial-boot-check -b -1`. The gateway must answer pings, or every update is rejected.

## Limits

- One server means no high availability: if it's down, so is the cluster API.
- bootc doesn't update the Pi's own firmware files.

## License

[Apache 2.0](LICENSE) for the files in this repo. The software inside the image keeps its own licenses.
