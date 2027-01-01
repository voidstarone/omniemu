# Sparkle

Finds, checks and installs new versions of OmniEmu.

`Sparkle.framework`, `bin/generate_appcast`, `bin/generate_keys` and
`bin/sign_update` come unchanged from the official 2.11.1 release
(https://github.com/sparkle-project/Sparkle/releases). To update, replace all
of them with those of a newer release.

Only builds made by `Scripts/release.sh` know where updates are, so a build
from Xcode or `Scripts/make-app.sh` never replaces itself.

They look in `appcast.xml` of the release marked as the latest on GitHub, which
`Scripts/publish-release.sh` makes. A core's release must never be marked so:
`Scripts/publish-core.sh` sees to that.

## The signing key

OmniEmu installs only updates signed with one private key, and trusts only a
list of cores signed with it (see `Scripts/core-release`). It is in the login
keychain of the Mac that makes releases, under the account `com.tlee.OmniEmu`;
`SUPublicEDKey` in `Sources/OmniEmu/Info.plist` is its public half. Keep a copy
somewhere safe. To write it to a file, and to read it in on another Mac:

    bin/generate_keys --account com.tlee.OmniEmu -x omniemu-update-key
    bin/generate_keys --account com.tlee.OmniEmu -f omniemu-update-key
