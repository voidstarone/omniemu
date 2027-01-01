# Updating a core without a new OmniEmu

    Scripts/publish-core.sh <core> <package folder>

publishes a build of any core that OmniEmu fetches, whether it is ours already or
still comes from libretro. Every OmniEmu newer than 0.4 that
has the core fetches it within a day, or at once with Check for Updates. The old
build plays until then, and makes way only while no game runs.

## The package folder

- `<core>_libretro.zip`: `<core>_libretro.dylib`, the folder
  `<core>_libretro_libs` if it needs libraries, and the folder `licenses`, which
  may be in either place
- the source as `.tar.gz`, which the licenses ask for
- `notes.md`, the text of the release

Try it with `--dry-run` first. It checks the package and says which number the
build will get.

## Options

- `--needs-app 0.6` when the build does not work with an older OmniEmu, for
  example because OmniEmu has to set a new option. Older ones keep the newest
  build that they can use.
- `--title "Core: ares (Mega Drive)"` instead of the last build's title, or of the
  core's name for a first build.

Which macOS the core needs is read from the core itself.

## A core that comes from libretro

Its first build here replaces libretro's on every Mac with Apple silicon; Intel
Macs keep libretro's, as our builds are not for them. OmniEmu cannot tell a core
it fetched from one the user put there, so it leaves a copy of the old one in
`Replaced`, in the folder of cores. Check first that save states still load.

## How OmniEmu finds out

The release `cores` on GitHub holds one file, `cores.json`: the list of builds
with their checksums, signed with the key that signs OmniEmu's updates. OmniEmu
ignores a list with another signature, and a core whose checksum is not the
listed one. `Scripts/list-core.sh` adds a published build to the list. Run it by
itself if a publication stopped between the two steps.

The builds in `LibretroCoreID.swift`, which not every core has, are the oldest that this OmniEmu can use.
Raise one only when OmniEmu needs something from a newer build: until the user
has that build, their games wait for the download.

## A bad build

It cannot be taken back, as OmniEmu never replaces a build by one with a lower
number. Publish the previous core again; it gets the next number.

## A new core

OmniEmu must know a core before it can fetch it, so the first build of a new
one still needs a new OmniEmu. Add it to `LibretroCoreID.swift` and to its console,
then publish it.
