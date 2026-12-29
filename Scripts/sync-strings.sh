#!/bin/bash
# Brings the string catalogs up to date with the text in the source code.
#
# Xcode does this by itself when it builds an app, but only for the text of the
# app's own target. The calibrator and the player's library have no catalog of
# their own: they run inside OmniEmu.app and OmniEmuPlayer.app and look their text
# up there.
#
# New text is added without translations; LocalizationTests fails until every
# language has it. Text that left the code is marked "stale" in the catalog.
#
# Usage: Scripts/sync-strings.sh [derived data folder]
set -euo pipefail
cd "$(dirname "$0")/.."

derived="${1:-build/strings}"
xcodebuild -project OmniEmu.xcodeproj -scheme OmniEmu -configuration Debug \
    -derivedDataPath "$derived" build -quiet

objects="$derived/Build/Intermediates.noindex/OmniEmu.build/Debug"

# sync <catalog> <target>...
sync() {
    local catalog="$1" target source file
    local arguments=()
    shift
    for target in "$@"; do
        while IFS= read -r -d '' file; do
            # Files deleted from the project leave their old output behind.
            source="$(plutil -extract source raw -o - "$file")"
            [[ -f "$source" ]] && arguments+=(--stringsdata "$file")
        done < <(find "$objects/$target.build" -path "*/$(uname -m)/*.stringsdata" -print0)
    done
    xcrun xcstringstool sync "$catalog" "${arguments[@]}"
}

sync Sources/OmniEmu/Resources/Localizable.xcstrings OmniEmu gun-calibrator OnGunCalibrationLib
sync Sources/OmniEmuPlayer/Localizable.xcstrings OmniEmuPlayer LibretroPlayerLib
