#!/usr/bin/env bash
# Checks which version the Pi would boot after staging and after confirming an
# update. Runs the image's own rpi-bootc-bootloader on made-up deployments.
# It writes to system paths, so run it only in a throwaway container:
#   podman run --rm -v "$PWD:/w:ro" -w /w <image> tests/boot-files.sh
set -euo pipefail
[[ -e /run/.containerenv ]] || { echo "Run this in a container." >&2; exit 2; }

fat=/fat
deployments=/sysroot/ostree/deploy/default/deploy
mkdir -p "$fat" /boot/loader/entries /ostree/test /etc/rpi-bootc-bootloader /stubs
echo TRYBOOT=1 >/etc/rpi-bootc-bootloader/tryboot.conf

# A plain directory stands in for the boot partition.
# shellcheck disable=SC2016 # The stubs expand these variables, not this script.
{
  printf '#!/bin/bash\nrmdir "$2" && ln -s "$1" "$2"\n' >/stubs/mount
  printf '#!/bin/bash\nrm "$1" && mkdir "$1"\n' >/stubs/umount
  printf '#!/bin/bash\ncat /status.json\n' >/stubs/bootc
}
chmod +x /stubs/*
export PATH=/stubs:$PATH MNTDEV=$fat

# bootc puts arguments from kargs.d after ostree=, so the test does too.
add_version() { # <entry number> <name>
  mkdir -p "$deployments/$2.0/usr/lib/modules/test"
  echo "# $2" >"$deployments/$2.0/usr/lib/modules/test/rpi-config.txt"
  ln -s "$deployments/$2.0" "/ostree/test/$2"
  echo "$2" >"/boot/kernel-$2"
  echo "$2" >"/boot/initrd-$2"
  printf 'options root=UUID=test rw ostree=/ostree/test/%s cgroup_enable=memory\nlinux /boot/kernel-%s\ninitrd /boot/initrd-%s\n' \
    "$2" "$2" "$2" >"/boot/loader/entries/ostree-$1.conf"
}
set_status() { # <booted version> <staged>
  echo "{\"status\":{\"staged\":$2,\"booted\":{\"ostree\":{\"checksum\":\"$1\",\"deploySerial\":0}}}}" >/status.json
}
kernel_in() { # <config file>
  cat "$fat/$(sed -n 's/^os_prefix=//p' "$fat/$1")vmlinuz"
}
expect() { # <step> <default version> <trial version>
  local got
  got="$(kernel_in config-bootc-default.txt) $(kernel_in tryboot.txt)"
  [[ $got == "$2 $3" ]] || { echo "FAIL $1: wanted '$2 $3', got '$got'"; exit 1; }
  echo "ok   $1: default is $2, trial is $3"
}

add_version 1 old
set_status old null
rpi-bootc-bootloader sync >/dev/null
expect "first install" old old

add_version 2 new
set_status old '{}'
rpi-bootc-bootloader sync >/dev/null
expect "update staged" old new
grep -q 'cgroup_enable=memory' "$fat/bootc/entries/ostree-2/cmdline.txt"

set_status new null
rpi-bootc-bootloader sync >/dev/null
expect "update confirmed" new old
