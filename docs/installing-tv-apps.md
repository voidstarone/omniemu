# Installing the TV apps

The TV apps show your OmniEmu library on a TV and play its games there. The games
run on the Mac, which sends picture and sound over your network.

| Device | App | Needs |
| --- | --- | --- |
| Android TV 9 or later | `AndroidApp` | network debugging turned on |
| LG TV with webOS | `TVApp` | a rooted TV with SSH; tried on a C3 with webOS 9 only |

## On the Mac

Open OmniEmu and turn on TV > Show Library on TV. The Mac and the TV must be
on the same network. If macOS asks, let OmniEmu use the local network.

## Android TV

You need Android Studio with Android SDK Platform 36, and `adb`, which is in the
SDK's `platform-tools` folder.

1. On the TV, open Settings > Device Preferences > About and press Build seven
   times. This turns on Developer options. Menu names differ between TVs.
2. In Developer options, turn on Network debugging. Some TVs call it USB debugging
   or ADB debugging.
3. Find the TV's IP address in its network settings.
4. Build and install, with your TV's address in place of `192.168.1.50`:

   ```sh
   export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
   export ANDROID_HOME="$HOME/Library/Android/sdk"
   cd AndroidApp
   ./gradlew assembleDebug
   adb connect 192.168.1.50:5555
   adb -s 192.168.1.50:5555 install -r app/build/outputs/apk/debug/app-debug.apk
   ```

   The first time, the TV asks whether to allow debugging from this Mac. Allow it.
   If `adb` said `unauthorized`, run the install line again.
5. Open OmniEmu from the TV's apps.

If the TV offers only Wireless debugging, choose Pair device with pairing code
there. Run `adb pair` with the address and port it shows, then `adb connect` with
the address and port on the Wireless debugging page, which are not the same.

Turn debugging off again when you are done.

To remove the app: `adb -s 192.168.1.50:5555 uninstall com.omniemu.android`.

## LG TV

The TV must be rooted, with its SSH server on and your public key allowed for
`root`. The [webOS Homebrew](https://www.webosbrew.org) project explains rooting
and says which TVs it works on. Rooting is at your own risk.

From the OmniEmu folder, with your key and your TV's address:

```sh
brew install zig sdl2-compat
git clone https://github.com/webosbrew/tv-native-apis.git ../tv-native-apis
TVApp/build.sh ../tv-native-apis
TVApp/install.sh ~/.ssh/your_tv_key 192.168.1.60
```

If SSH has never connected to this TV, run `ssh -i ~/.ssh/your_tv_key root@192.168.1.60`
once first and accept its host key.

The installer prints the TV's answer, which should say `installed`. Then open
OmniEmu from the TV's home screen.

## First start

The TV app looks for Macs by itself. The first time, it shows a four-digit code,
and OmniEmu on the Mac asks about the TV. Click Allow if the code is the same.

In a game, Back on the remote opens the menu with save states, settings such as the
picture and who plays with which controller, and Exit Game.

If several Macs show their library, the app asks which one to use. To change it
later, press Back on the shelves. Press Back once more to leave the app. A Mac that
opened OmniEmu later is noticed within about ten seconds.

The list shows each Mac's name from System Settings > General > About. A Mac that is
only called by its model, such as "MacBook Pro (2)", is shown with its user's name and
its chip instead.

## Controllers

Controllers connected to the Mac also work the TV apps: an app gets them when it
opens, and the Mac has them back a few seconds after it closes. The d-pad or left
stick moves, A (Cross) chooses, B (Circle) goes back, and the PS or Xbox button opens
the menu over a game. A game that runs on the Mac keeps the controllers.

To move them by hand, use Controllers at the top of the TV app, or TV > Use
Controllers on TV on the Mac. The choice lasts until the TV app closes.

To play with three or more on a console that needs a multitap, such as PlayStation,
connect all controllers before you start the game.

## Cameras

Games with a camera, such as those for the PlayStation 2's EyeToy, can look through
a webcam plugged into the TV's USB port. Set Camera to Automatic in the PlayStation 2
controls on the Mac; a TV without a camera gets the Mac's. Android asks for permission
the first time. The LG app only knows webcams that give JPEG pictures, as nearly all do.

## If something does not work

- **The TV finds no Mac:** check that Show Library on TV is on, and that no guest
  network or VPN separates the two.
- **You refused the TV by mistake:** quit OmniEmu on the Mac and open it again.
- **A game starts but no picture arrives:** allow OmniEmu on the Mac under System
  Settings > Privacy & Security > Local Network.
