# OmniEmu

A game library and emulator front end for macOS, with a built-in libretro player.

The version you can download has no light gun driver, because Apple has not
approved it for distribution. To use light guns, build OmniEmu for your own Mac.

## Build it with light gun support

You need:

- A RetroShooter gun (USB vendor `0x0483`, product `0x5750` or `0x5751`)
- macOS 27 and Xcode 27.2, or later
- An Apple Developer account that may sign DriverKit drivers and system
  extensions, added in Xcode > Settings > Accounts. We have only built with our
  own paid team.

Then run this with your own Team ID and an app id prefix of your choice:

```sh
git clone https://github.com/voidstarone/omniemu.git
cd omniemu
OMNIEMU_TEAM=ABCDE12345 OMNIEMU_ID_PREFIX=com.example Scripts/make-app.sh --guns
```

The app is built at `dist/OmniEmu.app`.

## Install it

1. Move `dist/OmniEmu.app` to `/Applications`. The driver does not load from
   anywhere else.
2. Open OmniEmu and follow the light gun page of the setup assistant.
3. In System Settings, allow the driver under General > Login Items & Extensions >
   Driver Extensions, and OmniEmu under Privacy & Security > Input Monitoring.
4. Unplug the guns and plug them in again.

The build runs only on Macs registered with your team, and does not update
itself. When its provisioning profile expires, build it again.

More detail: [Building OmniEmu with light guns](docs/building-with-light-guns.md).

## Play on a TV

There are apps for Android TV and for rooted LG TVs. See
[Installing the TV apps](docs/installing-tv-apps.md).

## License

[GPL-3.0-only](LICENSE), with an exception for libretro cores. See
[NOTICE.md](NOTICE.md).
