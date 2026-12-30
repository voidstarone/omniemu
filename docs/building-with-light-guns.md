# Building OmniEmu with light guns

The OmniEmu that can be downloaded has no light gun driver: Apple has to allow
such a driver before it can be given to others, and has not. You can build
OmniEmu with it for your own Mac.

The driver is for RetroShooter guns (USB vendor `0x0483`, products `0x5750` and
`0x5751`).

## What you need

- A Mac with macOS 27 or later, and Xcode 27.2 or later.
- An Apple Developer account whose team may sign DriverKit drivers and system
  extensions for development. OmniEmu's own team is a paid membership, and Xcode
  makes the profiles for it by itself. We have not tried other teams. If Xcode
  refuses the driver's entitlements, ask Apple for them:
  <https://developer.apple.com/system-extensions/>.

Sign in to that account under Xcode > Settings > Accounts first.

## Build

App ids belong to one team, so choose a prefix of your own:

```sh
OMNIEMU_TEAM=ABCDE12345 OMNIEMU_ID_PREFIX=com.example Scripts/make-app.sh --guns
```

`OMNIEMU_TEAM` is the Team ID from your membership details on
developer.apple.com. The build registers this Mac and the app ids with your
team, and leaves the app in `dist/OmniEmu.app`.

## Install

1. Move `dist/OmniEmu.app` to `/Applications`. macOS loads drivers only from there.
2. Open it. The setup assistant has a page for light guns; later, the switch is
   Preferences > Features > Gun daemon.
3. Allow the driver in System Settings > General > Login Items & Extensions >
   Driver Extensions, and OmniEmu under Privacy & Security > Input Monitoring.
4. Unplug the guns and plug them in again.

The app runs only on Macs registered with your team, and only until its
provisioning profile expires. Then build it again. It does not update itself.

## The switch

Light guns are the feature `lightGuns`, which `--guns` turns on by default. It is
not in Preferences. To set it in any build, quit OmniEmu and run:

```sh
plutil -replace features.lightGuns -bool true ~/Library/Application\ Support/OmniEmu/config.plist
```

Turning it on does not add the driver to an app that came without it.

The white border for Sinden guns is a feature of its own, `sinden`. It is off in
every build, and needs `lightGuns` as well:

```sh
plutil -replace features.sinden -bool true ~/Library/Application\ Support/OmniEmu/config.plist
```
