#!/bin/sh
# Waits until an Android emulator reaches this computer (10.0.2.2). GitHub's
# emulator sometimes has no Wi-Fi after its start; switching it off and on
# brings it back. Never fails: the tests say themselves what is missing.
device=$1
for try in $(seq 1 40); do
  if adb -s "$device" shell ping -c 1 -W 1 10.0.2.2 >/dev/null 2>&1; then
    echo "$device reaches this computer (try $try)"
    exit 0
  fi
  if [ $((try % 15)) -eq 0 ]; then
    echo "$device has no network yet: Wi-Fi off and on"
    adb -s "$device" shell svc wifi disable
    adb -s "$device" shell svc wifi enable
  fi
  sleep 1
done
echo "$device does not reach this computer"
adb -s "$device" shell ip addr || true
exit 0
