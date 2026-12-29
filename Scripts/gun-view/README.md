# Gun view

Live 3D view of both RetroShooter guns and the TV, for debugging aim.

    python3 Scripts/gun-view/gunview.py          # real guns
    python3 Scripts/gun-view/gunview.py --demo   # made-up guns

Needs Python 3.9+ and a browser with WebGL; nothing to install, no network.
Add `--host 0.0.0.0` to watch from another computer (anyone on the network
can then see the page).

**Measured:** each gun's aim point, buttons, report rate and raw reports.
**Not measured:** where the gun is. Its reports hold only X, Y and buttons,
no distance, angle or roll. Type in where each player stands; the gun is
drawn there and turned toward its aim point.

The gun's camera sees the four sensors around the TV, and with the sensor
spacing and camera lens known, those four image points would give the full
position and angle (a perspective-n-point solve). The firmware keeps the
four points to itself and sends only the resulting X, Y, which many
positions share. If a way to read the points turns up, solve for the pose in
the source or tracker and pass it on in place of the typed-in position.

Aim is the gun's own output (0..1023, 0..767), without the correction OmniEmu
adds on top.

## Per system

- **macOS:** allow Input Monitoring for the terminal. Guns are opened shared.
- **Linux:** reading `/dev/hidraw*` needs a udev rule, then a replug:
  `KERNEL=="hidraw*", ATTRS{idVendor}=="0483", ATTRS{idProduct}=="57[45][01]", TAG+="uaccess"`
  in `/etc/udev/rules.d/70-light-guns.rules`
- **Windows:** uses Raw Input, so raw report bytes are not shown.

`web/vendor` is three.js 0.188.0 (`three.core.js`, `three.module.js` minified with
esbuild) and its OrbitControls.

Tests: `python3 Scripts/gun-view/test_gunview.py`
