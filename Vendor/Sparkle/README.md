# Sparkle

Finds, checks and installs new versions of OmniEmu.

`Sparkle.framework`, `bin/generate_appcast` and `bin/generate_keys` come
unchanged from the official 2.11.1 release
(https://github.com/sparkle-project/Sparkle/releases). To update, replace all
of them with those of a newer release.

Only builds made by `Scripts/release.sh` know where updates are, so a build
from Xcode or `Scripts/make-app.sh` never replaces itself.

They look in `appcast.xml` of the release marked as the latest on GitHub, which
`Scripts/publish-release.sh` makes. A core's release must never be marked so:
publish those with `gh release create --latest=false`.

## The signing key

OmniEmu installs only updates signed with one private key. It is in the login
keychain of the Mac that makes releases, under the account `com.tlee.OmniEmu`;
`SUPublicEDKey` in `Sources/OmniEmu/Info.plist` is its public half. Keep a copy
somewhere safe. To write it to a file, and to read it in on another Mac:

    bin/generate_keys --account com.tlee.OmniEmu -x omniemu-update-key
    bin/generate_keys --account com.tlee.OmniEmu -f omniemu-update-key
