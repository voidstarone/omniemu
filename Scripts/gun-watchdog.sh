#!/bin/zsh
# gun-watchdog: manual fallback for the OmniEmu gun watchdog daemon on
# machines without the app. Kills scratch gunwarp tools unless gun cursor
# control is explicitly enabled (the app writes the opt-in flag) AND at
# least one Retro Shooter gun is plugged in. gunwarp warps the system
# cursor to the virtual mouse position; without this it keeps pinning the
# cursor at the screen edge forever.
set -u

FLAG=/var/tmp/com.tlee.OmniEmu.gun-cursor-enabled

while true; do
  enabled=0
  [[ -f $FLAG ]] && [[ $(cat $FLAG) == "1" ]] && enabled=1
  count=$(ioreg -r -c IOUSBHostDevice 2>/dev/null | grep -c "3A-3H Retro Shooter")
  if [[ $enabled -eq 0 || $count -eq 0 ]]; then
    # Exact match on the process name (the executable's basename, never
    # its arguments): gunwarp, ./gunwarp, gunwarp2, gunwarp3 from
    # /private/tmp die; an editor or grep that merely mentions "gunwarp"
    # does not. Same rule as GunWatchdogCore.isGunwarpExecutable.
    pkill -x 'gunwarp[0-9]*' 2>/dev/null
  fi
  sleep 1
done
