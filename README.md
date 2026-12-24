# pi5-bootc-k3s

A small k3s cluster on Raspberry Pi 5, built as one [bootc](https://bootc-dev.github.io/bootc/) image. The Pis boot from USB SSDs and use Wi-Fi. Bad updates undo themselves.

> **Experimental**, as is the AlmaLinux base image. Two Pis together are not tested yet.

## Install a Pi

You need a Mac with podman (rootful machine) and an SSH key.

1. Connect the SSD to the Mac and install the image. **This erases the SSD.**

   ```bash
   scripts/flash.sh pi-server --server               # first Pi, starts the cluster
   scripts/flash.sh pi-worker-1 --join <server-ip>   # every other Pi
   ```

2. Connect the SSD to the Pi, without an SD card, and turn it on. It joins the cluster within about two minutes. Log in with `ssh pi@<hostname or IP>`.
3. For the first Pi, set a fixed IP address in your router. For `kubectl`, copy its `/etc/rancher/k3s/k3s.yaml` and replace `127.0.0.1` with that address. **This file gives full access to the cluster.**

To reinstall a worker under the same name, run `kubectl delete node <name>` first.

**Never commit** the Wi-Fi password, the k3s token or `k3s.yaml`, or build them into the image.

## Update

1. Merge a Renovate pull request, or change a version in the [`Containerfile`](Containerfile).
2. Push a tag such as `v0.2.0`. CI publishes the image.
3. On one Pi at a time, run the command below. The Pi restarts and tries the new version.

   ```bash
   sudo bootc switch --apply ghcr.io/notniknot/pi5-bootc-k3s:<version>
   ```

4. After a few minutes, check the version with `sudo bootc status`, then run `scripts/smoke-test.sh <kubectl-context>` on your computer.

Update workers first, but for a new k3s minor version update the server first.

**Going back doesn't restore data.** Before a k3s update on the server, stop k3s and back up `db` and `token` in `/var/lib/rancher/k3s/server`.

## When an update fails

| Failure | Result |
|---|---|
| Wi-Fi, gateway or k3s not healthy within 10 minutes | Returns to the old version |
| Kernel crash, hang or missing root disk | Returns to the old version |
| Hang before Linux starts | Power cycle the Pi yourself |
| Smoke test fails | Switch to the previous version yourself |

To see why: `sudo journalctl -u trial-boot-check -b -1`. The gateway must answer pings, or every update is rejected.

## Limits

- If the server is down, so is the cluster API.
- bootc doesn't update the Pi's own firmware files.

## License

[Apache 2.0](LICENSE) for this repo. The software inside the image keeps its own licenses.
