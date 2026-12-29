import GameContents

// What reads the insides of games, as the app's own names for it. The reader
// itself, `ZipDirectoryReaderImpl`, is left out on purpose: only a composition
// root creates it, and imports `GameContents` for that.
typealias ZipMember = GameContents.ZipMember
typealias ZipDirectoryReading = GameContents.ZipDirectoryReading
typealias DOSGameListing = GameContents.DOSGameListing
typealias DOSLaunchPlan = GameContents.DOSLaunchPlan
typealias DOSProgramPicker = GameContents.DOSProgramPicker
typealias DOSGameTree = GameContents.DOSGameTree
