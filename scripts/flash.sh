#!/bin/bash
# Builds the image and installs it on an SSD connected to this Mac, erasing it.
# The Pi starts a new cluster or joins an existing one on its first boot.
# Needs podman with a rootful machine.
set -euo pipefail
cd "$(dirname "$0")/.."

usage="Usage: $0 <hostname> --server | --join <server-ip>"
host=${1:-}
server=${3:-}
token=
key=${SSH_KEY:-$HOME/.ssh/id_ed25519.pub}
image=localhost/pi5-bootc-k3s
volume=pi5-flash
# The version AlmaLinux pins for its own Pi images; newer ones lack a needed option.
builder=quay.io/centos-bootc/bootc-image-builder@sha256:2b52843ea2bfda73b0a08d97e76b734393b1d3a804681b9fabb26723bd3a2f0b

die() { echo "$1 The disk was not changed." >&2; exit 1; }
[[ $host =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]] || die "$usage"
[[ ${2:-} == --server && $# -eq 2 || ${2:-} == --join && $# -eq 3 && $server =~ ^[A-Za-z0-9.-]+$ ]] || die "$usage"
[[ -r $key ]] || die "No SSH public key at $key. Set SSH_KEY to use another one."
[[ $(podman info --format '{{.Host.Security.Rootless}}') == false ]] || die "Podman must run as root."

disks=$(diskutil list external physical | awk '/^\/dev\//{print $1}')
[[ $(wc -w <<<"$disks") -eq 1 ]] || die "Connect exactly one external disk."
disk=$disks

if [[ -n $server ]]; then
  token=$(ssh -n -i "${key%.pub}" "pi@$server" sudo cat /var/lib/rancher/k3s/server/node-token) ||
    die "Could not read the join token from $server."
  [[ $token == K10* ]] || die "$server didn't return a valid join token."
fi

wifi=$(networksetup -listallhardwareports | awk '/Wi-Fi/{getline; print $2}')
default=$(networksetup -listpreferredwirelessnetworks "$wifi" | sed -n '2s/^[[:space:]]*//p')
read -r -p "Wi-Fi name [$default]: " ssid
ssid=${ssid:-$default}
read -r -p "Wi-Fi country code, such as DE: " country
[[ $country =~ ^[A-Z]{2}$ ]] || die "The country code needs two capital letters."
echo "Approve the macOS prompt to use the saved Wi-Fi password, or deny it to type the password."
psk=$(security find-generic-password -D "AirPort network password" -a "$ssid" -w 2>/dev/null) || {
  read -r -s -p "Wi-Fi password (hidden): " psk; echo
}
[[ ${#psk} -ge 8 && ${#psk} -le 63 ]] || die "The Wi-Fi password needs 8 to 63 characters."

echo "Building the image..."
# The disk image holds the Wi-Fi password and token, so it never outlives this script.
trap 'podman volume rm -f "$volume" >/dev/null' EXIT
podman volume rm -f "$volume" >/dev/null
podman build -q -t "$image" . >/dev/null
podman run --rm -i --privileged --security-opt label=type:unconfined_t --entrypoint /bin/bash \
  -v "$volume:/output" -v /var/lib/containers/storage:/var/lib/containers/storage "$builder" -c '
    cat >/config.toml
    bootc-image-builder build --no-default-kernel-args --config /config.toml \
      --type raw --rootfs xfs --local "$0" >/tmp/log 2>&1 || { cat /tmp/log >&2; exit 1; }' \
  "$image" <<X
[[customizations.user]]
name = "pi"
groups = ["wheel"]
key = "$(<"$key")"
X

in_image() { podman run --rm -i --privileged -v /dev:/dev -v "$volume:/o" "$image" "$@"; }
# shellcheck disable=SC2016 # The container expands these variables, not this script.
printf '%s\n' "$host" "$country" "$ssid" "$psk" "$server" "$token" | in_image bash -euo pipefail -c '
  read -r host; read -r country; IFS= read -r ssid; IFS= read -r psk; read -r server; read -r token
  loop=$(losetup -f --show -P /o/image/disk.raw)
  trap "umount /fat /sysroot /boot 2>/dev/null || true; losetup -d $loop" EXIT
  sleep 1
  mkdir /fat
  mount "${loop}p3" /sysroot
  mount "${loop}p2" /boot

  # Pi firmware files, then the kernel and boot settings
  mount "${loop}p1" /fat
  cp -r /usr/lib/ostree-boot/. /fat/
  # USB boot may need this with a 3A power supply.
  echo usb_max_current_enable=1 >/fat/config-bootc-common.txt
  umount /fat
  MNTDEV=${loop}p1 rpi-bootc-bootloader sync >/dev/null

  put() { mkdir -p "$(dirname "$etc/$1")"; install -m "$2" /dev/stdin "$etc/$1"; chcon "system_u:object_r:$3:s0" "$etc/$1"; }
  etc=$(echo /sysroot/ostree/deploy/default/deploy/*.0/etc)
  put hostname 0644 hostname_etc_t <<<"$host"
  put sudoers.d/pi 0440 etc_t <<<"pi ALL=(ALL) NOPASSWD:ALL"
  put modprobe.d/wifi-country.conf 0644 modules_conf_t <<<"options cfg80211 ieee80211_regdom=$country"
  # Let the base image grow the root disk on real hardware too, not only in VMs.
  printf "[Unit]\nConditionVirtualization=\n" | put systemd/system/bootc-generic-growpart.service.d/pi.conf 0644 systemd_unit_file_t
  nmcli --offline connection add type wifi con-name wifi ssid "$ssid" \
    wifi-sec.key-mgmt wpa-psk wifi-sec.psk "$psk" |
    put NetworkManager/system-connections/wifi.nmconnection 0600 NetworkManager_etc_rw_t

  role=server
  if [[ -n $server ]]; then
    role=agent
    printf "server: https://%s:6443\ntoken: %s\n" "$server" "$token" | put rancher/k3s/config.yaml 0600 etc_t
  fi
  ln -s /usr/lib/systemd/system/k3s@.service "$etc/systemd/system/multi-user.target.wants/k3s@$role.service"'
unset psk token

diskutil list "$disk"
read -r -p "Everything on $disk will be erased. Type ERASE to continue: " answer
[[ $answer == ERASE ]] || die "Stopped."
echo "Enter your Mac password. Writing and checking takes about 4 minutes."
sudo -v
diskutil unmountDisk "$disk" >/dev/null
raw=${disk/disk/rdisk}
want=$(in_image sha256sum /o/image/disk.raw | cut -d' ' -f1)
size=$(in_image stat -c %s /o/image/disk.raw)
in_image cat /o/image/disk.raw | sudo dd of="$raw" bs=4m iflag=fullblock
got=$(sudo dd if="$raw" bs=4m count=$((size / 4194304)) 2>/dev/null | shasum -a 256 | cut -d' ' -f1)
[[ $got == "$want" ]] || { echo "CHECK FAILED: the disk doesn't match the image. Don't use it." >&2; exit 1; }
diskutil eject "$disk"
echo "Done. Connect the SSD to the Pi and turn it on, then: ssh pi@$host (or its IP address)"
