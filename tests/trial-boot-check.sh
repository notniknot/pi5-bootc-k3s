#!/usr/bin/env bash
# Runs the trial boot check with stand-ins for the system commands.
# Needs Linux, bash and jq: podman run --rm -v "$PWD:/w:ro" -w /w <image> tests/trial-boot-check.sh
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"

stub() { printf '#!/usr/bin/env bash\n%s\n' "$2" >"$tmp/bin/$1"; chmod +x "$tmp/bin/$1"; }
# shellcheck disable=SC2016 # The stubs expand these variables, not this script.
{
  stub nmcli '[[ $NM == down ]] && exit 8; [[ $* == *device* ]] && { echo "$WIFI_DEVICE"; exit; }; echo "$WIFI_PROFILE"'
  stub ip 'echo "$ROUTE"'
  stub ping 'exit "$PING"'
  stub systemctl 'case $1 in
    reboot) echo reboot >>"$LOG" ;;
    is-enabled) [[ $3 == "$ROLE.service" ]] ;;
    is-active) [[ $3 == "$ROLE.service" && $K3S_ACTIVE == yes ]] ;;
  esac'
  stub k3s 'echo "{\"status\":{\"nodeInfo\":{\"bootID\":\"$NODE_BOOT_ID\"},\"conditions\":[{\"type\":\"Ready\",\"status\":\"$NODE_READY\"}]}}"'
  stub rpi-bootc-bootloader 'echo "$1" >>"$LOG"; exit "$SYNC"'
}
printf '\0\0\0\1' >"$tmp/trial"
printf '\0\0\0\0' >"$tmp/normal"
echo this-boot >"$tmp/boot_id"
echo 'node-name: pi-agent' >"$tmp/config.yaml"

failures=0
# expect <name> <expected actions> [VAR=value ...]
expect() {
  local name=$1 want=$2 got
  shift 2
  : >"$tmp/log"
  env PATH="$tmp/bin:$PATH" LOG="$tmp/log" TRIAL_FLAG="$tmp/trial" BOOT_ID_FILE="$tmp/boot_id" \
    K3S_CONFIG="$tmp/config.yaml" TIMEOUT=2 INTERVAL=0.2 \
    WIFI_PROFILE=802-11-wireless WIFI_DEVICE=wifi:connected ROUTE="default via 192.0.2.1 dev wlan0" \
    PING=0 NM=up ROLE=k3s-agent K3S_ACTIVE=yes NODE_BOOT_ID=this-boot NODE_READY=True SYNC=0 "$@" \
    bash rootfs/usr/libexec/trial-boot-check >"$tmp/out" 2>&1
  got=$(paste -sd' ' "$tmp/log")
  if [[ $got == "$want" ]]; then
    echo "ok   $name"
  else
    echo "FAIL $name: wanted '$want', got '$got'"
    sed 's/^/     /' "$tmp/out"
    failures=$((failures + 1))
  fi
}

expect "healthy agent is kept" "sync"
expect "healthy server is kept" "sync" ROLE=k3s
expect "wired Pi without k3s is kept" "sync" ROLE=none WIFI_PROFILE=802-3-ethernet WIFI_DEVICE=wifi:disconnected
expect "normal boot does nothing" "" TRIAL_FLAG="$tmp/normal" PING=1
expect "missing trial flag does nothing" "" TRIAL_FLAG="$tmp/missing" PING=1
expect "Wi-Fi down is rejected" "reboot" WIFI_DEVICE=wifi:disconnected
expect "Wi-Fi still connecting is rejected" "reboot" "WIFI_DEVICE=wifi:connecting (configuring)"
expect "NetworkManager not running is rejected" "reboot" NM=down
expect "no default route is rejected" "reboot" ROUTE=
expect "unreachable gateway is rejected" "reboot" PING=1
expect "stopped k3s is rejected" "reboot" K3S_ACTIVE=no
expect "node not ready is rejected" "reboot" NODE_READY=False
expect "Ready from an earlier boot is rejected" "reboot" NODE_BOOT_ID=old-boot
expect "failed sync is rejected" "sync reboot" SYNC=1

exit "$((failures > 0))"
