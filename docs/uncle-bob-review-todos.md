# Uncle Bob Review — Todo List

2026-11-25 · commit 11d9daa · 146 Swift files, ~20k LOC · 100 findings (28 high, 61 medium, 11 low)
`(v)` = spot-checked in source, confirmed real.

## Input, Recoil & Sinden

- [x] **(HIGH)** `MultiCursorController.swift:38` — SRP: 742-line class owns device registry, polling, NSEvent tracking, classification, pinning, triggers, observers. Split into CursorDeviceTracker, SystemCursorTracker, GunPlayerClassifier, TriggerBroker; facade keeps API.
- [x] **(HIGH)** `GunHardware.swift:4` — DRY: PID sets re-declared in MultiCursorController.swift:710-724, HIDGamepadSource.swift:390, RS3ReaperDriver.swift:10, RS3ReaperProfile (GunHardware.swift:194), GunModel.virtualSlot:66. Route all through GunModel.
- [x] **(HIGH)** `MultiCursorController.swift:294` — addDevice ~110 lines; HID open/close lifecycle pasted in HIDGamepadSource.swift:143 and CalibrationOverlayController.swift:334. Extract HIDDeviceSession.
- [x] **(MED)** (v) `MultiCursorController.swift:710` — isRealGunPID misses Reaper 0x5740/0x5741; daemon exclusion + HIDGamepadSource miss Reaper guns. Use GunModel.seizedPIDs.
- [x] **(MED)** `SindenHelperLib/SindenOverlay.swift:163` — .show with pid nil never stops old windowFitter; stale 0.5s timer refits old window. Stop + nil fitter at top of .show.
- [x] **(MED)** `Sinden/SindenOverlay.swift:27` — show() posts distributed notification before helper registered; first show after spawn can drop. Add ack/retry or helper queries last state on launch.
- [x] **(MED)** `MultiCursorController.swift:624` — rebuildCursors mutates triggerArmed/previousButtons during axis polling. Move arming into handleValue; keep rebuild pure.
- [x] **(MED)** `LightGunDriver.swift:96` — makeDevice(descriptor:baudRate:) duplicates LightGunDriver.baudRate. Drop parameter.
- [x] **(MED)** `RecoilOutputRouter.swift:23` — route() and playerIndex() vocabularies disagree; untagged Bullets/Clip/Hit outputs silently dropped. One keyword-to-kind table.
- [x] **(MED)** `RecoilSession.swift:216` — INI cmw writes use try?, invisible failure. Log sendRaw failures or return error.
- [x] **(MED)** `RecoilService.swift:210` — defaultINILoader conflates missing with corrupt INI; game silently gets no recoil. Distinguish, publish/log.
- [x] **(MED)** `RecoilService.swift:141` — player identity positional (index→P1/P2), disagrees with persisted per-PID player switch. Feed persisted assignment into slot assignment.
- [x] **(MED)** `CalibrationOverlayController.swift:8` — doc claims fixed PID mapping; code keys by any PID, labels by product-name suffix, filters on "Retro Shooter" substring. Correct comment, classify via GunModel.
- [x] **(MED)** `MultiCursorController.swift:434` — classifyPlayer hard-codes 0x4F...0x52 arrow-key rule duplicating ReaperKeyMap. Derive from ReaperKeyMap.
- [x] **(MED)** `MultiCursorController.swift:547` — NSScreen.main is key-window screen, not primary; comment + behavior wrong on multi-display. Use CGMainDisplayID()/screens.first.
- [x] **(MED)** `MultiCursorController.swift:289` — deinit assumeIsolated traps on non-main release (also HIDGamepadSource.swift:138, CalibrationOverlayController.swift:191). Require owners stop() before release.
- [x] **(LOW)** `GamepadController.swift:36` — setExcludedGunPIDs(_ excludeReal: Bool) misnamed; rename setRealGunsExcluded(_:) or take PID set.
- [x] **(LOW)** `HIDGamepadSource.swift:360` — isAbsolute copied from MultiCursorController.swift:732. Shared IOHIDElement helper.
- [x] **(LOW)** `MultiCursorController.swift:254` — `_ = localMouseMonitor` no-op; CalibrationOverlayController.swift:20 state property never read. Remove both.
- [x] **(LOW)** `MultiCursorController.swift:567` — magic 0.004/range sensitivity, 125 Hz, 512 threshold, hat 0-7 unnamed. Name constants.

## Emulators & Launcher

- [x] **(HIGH)** (v) `ProcessLauncher.swift:60` — termination handler unconditionally nils self.process; relaunch race wipes live process. Capture spawned process/generation; clear only on identity match.
- [x] **(HIGH)** `EmulatorProviderFactory.swift:7` — Factory typealias: 7 positional params, 6 discarded with _, unlabeled Bools, MAME-only deps. Dependency struct or per-backend closures.
- [x] **(HIGH)** `ConsoleLauncher.swift:34` — ConsoleLauncher ≈ RetroArchLauncher (RetroArchProvider.swift:135); MAMELauncher repeats spawn/onFailure/terminate. One process-backed GameLauncher with arguments-builder strategy.
- [x] **(HIGH)** `MAMEProvider.swift:18` — init mixes policy + assembly (50 lines). Extract MAMELaunchPlan assembler.
- [x] **(HIGH)** `MAMEProvider.swift:87` — buildGames 75 lines, 3 nested branches, title computed twice. Extract softwareGame/machineGame/orphan builders.
- [x] **(HIGH)** `EmulatorProviderFactory.swift:39` — backend identity registered 3× (specs, factories, knownBackends). One backend descriptor list.
- [x] **(HIGH)** `ConsoleCatalog.swift:67` — configuredConsoles switches on emulatorID literals, MAME-only params, silent [] for future backends. Descriptor-driven registry iteration.
- [x] **(MED)** `FallbackBezelGenerator.swift:52` — empty Data() written as valid PNG forever on render failure. Data?/throw, skip write, validate non-empty.
- [ ] **(MED)** `PCSX2Provider.swift:46` — sync scan + ISO sector reads on main actor (DuckStation, RPCS3 same); comment claims "cheap". Off main actor or async; drop rationale.
- [x] **(MED)** `DiscMetadataReader.swift:19` — serial regex + normalize composition duplicated 4×. One matcher parameterized by pattern/grouping.
- [x] **(MED)** `MediaScanner.swift:47` — scan/scanFolders duplicate enumeration + error logging. Shared listDirectory helper.
- [x] **(MED)** `ConsoleCatalog.swift:94` — prettyMachine reimplements GameDefinition.prettySystem. Shared formatting type.
- [x] **(MED)** `ConsoleCatalog.swift:102` — 20-case switch re-encodes machine→libretro pairs. [machine: libretroName] table.
- [x] **(MED)** `DuckStationGameDB.swift:35` — DB opened + schema probed per game call. Lazy cached connection + prepared statement.
- [x] **(MED)** `MAMECtrlrConfig.swift:102` — systemSection: 3 same-typed positionals, transposition compiles silently. [MAMEControllerKind: MAMEDeviceAssignment] mapping.
- [x] **(MED)** `MAMELauncher.swift:94` — makeRomShim: hidden activeShim state, FileManager.default bypasses injected FileSystem, cleanup relies on all callbacks. Shim handle + injected FileSystem + one cleanup point.
- [x] **(MED)** `DuckStationProvider.swift:65` — systemKey/systemTitle literals duplicate Self.console (PCSX2, RPCS3 same). Derive from Self.console.
- [x] **(MED)** `EmulatorDetector.swift:158` — roots append/filter/rebuild of developer dir; semantics hinge on basename. Explicit bundleRoots + developerRoot.
- [x] **(MED)** `MAMEInputProbe.swift:92` — readDataToEndOfFile no timeout, exit status unchecked; hang forever or failure as success. Deadline + terminationStatus check.
- [x] **(LOW)** `PCSX2Provider.swift:100` — prettify shim only used by tests. Point tests at DiscNaming.prettify, delete.

## Library & Config

- [x] **(HIGH)** (v) `AppConfig.swift:358` — failed try? save ignored, legacy config.json deleted anyway. Data loss. Save with try; delete legacy only after success; log. (Line 313 same pattern.)
- [x] **(HIGH)** (v) `ArtworkResolver.swift:48` — invalidate key "id:short" never matches cache key "id:short|parent". Downloads invisible until relaunch. Shared key builder or prefix invalidation.
- [x] **(HIGH)** `GameDefinition.swift:96` — applying round-trips overrides through rawControlType strings; "Joystick" on 6-button game comes back Fight Stick; consoleKey != "arcade" re-adds Gamepad. Stored override set authoritative.
- [x] **(HIGH)** `AppConfig.swift:368` — finalized does tilde/prune/migrations/detection/rebuild with shared changed out-flag. Split sanitize/migrate/detect, each returns own flag.
- [x] **(HIGH)** `GameLibrary.swift:135` — loadNext terminal branch does timeout/dedupe/merge/availability/sort/persist/refresh/notify with recursive accumulator. Extract finishScan + scan-state type.
- [ ] **(HIGH)** `AppConfig.swift:573` — one setting = edits to property, CodingKeys, init(from:), encode(to:), makeDefault, 14-arg rebuild; forgotten decode = silent wrong default. Field table / memberwise defaults.
- [x] **(MED)** `GunPlayerStore.swift:31` — try? everywhere; cannot clear stored players; bypasses FileSystem/quarantine. Inject FileSystem, empty = deletion, log failures.
- [ ] **(MED)** `FilterState.swift:10` — lightGunOnly + emulatorID/systemKey duplicate facets; two representations can diverge. Delete legacy fields.
- [x] **(MED)** `MAMEControllerMapping.swift:47` — mapped kinds enumerated 3× as switches + constant; drift risk. [ControllerKind: MAMEDeviceAssignment] store, derive mappedKinds.
- [x] **(MED)** `GameLibrary.swift:7` — 5 reasons to change in 391 lines. Split LibraryCache, ScanCoordinator, LibraryFilter; facade.
- [ ] **(MED)** `ArtworkFetcher.swift:110` — save secretly invalidates + posts untyped NotificationCenter event from detached task. Return URL; caller invalidates/publishes typed port.
- [x] **(MED)** `AppConfig.swift:553` — Failable discards decode errors silently, never sets changed; broken entries persist. Log per entry, mark changed.
- [x] **(MED)** `AppPaths.swift:50` — String?? + ?? nil swallows failures, silently redirects persistence; relative paths accepted despite comment. One do/catch, absolute-only.
- [x] **(MED)** `FileSystem.swift:23` — mountedVolumeRoots on protocol extension with FileManager.default; fakes report real mounts. Declare in protocol, implement in DefaultFileSystem.
- [x] **(MED)** `ArtworkResolver.swift:52` — resolve repeats probe loop for shortName and parentShortName. Extract probe(_:in:).
- [x] **(MED)** `AppConfig.swift:143` — SindenBorderConfig mixes decodeIfPresent and plain decode; partial config throws, whole section silently discarded. decodeIfPresent everywhere.
- [x] **(MED)** `MAMEMetadataStore.swift:216` — runMAME: ~80 lines hand-rolled threading (semaphore, DispatchSource, cleanup, success inference). Extract ProcessRunner.
- [x] **(MED)** `LibraryVolumeTracker.swift:167` — refresh assembles LibraryVolume twice + force unwrap next[$0]!. Derive one record per root, safe lookup.
- [x] **(MED)** `FavoriteStore.swift:11` — load-decode-normalize-persist scaffolding duplicated 3× (GameInfoOverridesStore.swift:27, MAMEGameMappingStore.swift:15); sync disk writes from @MainActor init. Generic JSONFileStore&lt;T&gt;, defer persistence.
- [x] **(LOW)** `MAMEControllerMapping.swift:116` — minimumIndex(for:) ignores argument, always 1; doc promises per-kind policy. Delete or implement.

## Cabinet UI & App

- [x] **(HIGH)** `AppDelegate.swift:56` — finishLaunching() 167 lines mixed levels. Composition root returning LaunchServices; split steps.
- [x] **(HIGH)** `AppDelegate.swift:4` — AppDelegate owns menus, recoil, Sinden, volumes, calibration, prefs, MAME probe, termination. Coordinators; thin adapter.
- [x] **(HIGH)** `CabinetWindowController.swift:8` — ~590 lines: window lifecycle + polling + calibration + gamepad + panels + bezels + Sinden. CabinetSessionController split.
- [x] **(HIGH)** `CabinetPanelSceneView.swift:21` — 1,061-line view: SceneKit graph + projection math + OBJ loading + animations. PanelSceneBuilder, PanelProjection, PanelAnimator.
- [x] **(HIGH)** `AppDelegate.swift:11` — IUOs valid only after finishLaunching; order enforced by comments/crashes. LaunchServices struct of lets passed explicitly.
- [x] **(HIGH)** `CabinetBezelView.swift:224` — panelControl(at:) (and selectorHit:246) mutates frame + forces projection inside hit-test. Sync in layout() only; queries read-only.
- [x] **(HIGH)** `CabinetPanelSceneView.swift:260` — makeProjection() duplicates updateProjection() math (line 994); hand-kept sync or hit rects drift. updateProjection reads makeProjection.
- [x] **(MED)** `CabinetWindowController.swift:340` — gun-slot + 4095 normalization reimplemented in GunCalibrationWindowController:148/208; calibration and gameplay can disagree. Shared gunSlot/rawToNormalized.
- [x] **(MED)** `CabinetWindowController.swift:237` — exit()/tearDown() drifted (tearDown omits unhide, resetDpad, systemCursorWindow clear); GunCalibrationWindowController repeats scaffold. GunInputSession start()/stop().
- [x] **(MED)** `CabinetWindowController.swift:405` — press-coalescing guard hand-written 3× (405/436/558). PressCoalescer value type.
- [x] **(MED)** `CabinetWindowController.swift:548` — handleGunTrigger 47 lines everything. resolveHit() + per-hit handlers.
- [x] **(MED)** `CabinetWindowController.swift:38` — GamepadController() + CabinetInputRouter() hard-coded despite 10 injected deps. Inject both.
- [ ] **(MED)** `AppDelegate.swift:417` — apply() NSLogs emulator/screen/path changes it can't honor; saved prefs silently dead until relaunch. Return UnappliedChange list, surface in Preferences.
- [x] **(MED)** `CabinetFilterViewModel.swift:72` — toggle()/isChecked() both switch FilterFacet.Name. Operations on FilterFacet or table keyed by name.
- [x] **(MED)** `CabinetInputRouter.swift:11` — actions re-switched outside apply(); .launch/.activateFilterChip/.scrollFilter silently dropped despite "single funnel" doc. Route through apply() or delete action(forGunHit:).
- [x] **(MED)** `ControllersTabView.swift:216` — device→player assignment rules + copy inside view, untestable. AppKit-free GunDeviceSelection model.
- [x] **(MED)** `AppDelegate.swift:552` — toggleSindenBorder/toggleManualSindenBorder duplicate persistence; apply() never shows/hides overlay. One setSindenEnabled() for menu/cabinet/apply.
- [x] **(LOW)** `CabinetLibraryViewController.swift:247` — grid size/spacing (330/286/14) re-hard-coded; insets ignored in column count. Store at install time.
- [x] **(LOW)** `ControllersTabView.swift:31` — dextActive assigned never read. Delete or use.
- [x] **(LOW)** `CabinetWindowController.swift:430` — handleSelectorPress doc stale + contradictory. One accurate sentence.

## Library UI, Preferences & Wizard

- [x] **(HIGH)** (v) `SetupWizardWindowController.swift:330` — checkboxToggled updates only previouslyUnchecked; finishTapped reads stale row.selected. Unchecked emulator still saved. Update rows by id or derive at Finish.
- [x] **(HIGH)** `SetupWizardWindowController.swift:352` — save failure NSLogged then onComplete/close run; setup silently discarded, wizard re-shows. Present error, return without completing.
- [x] **(HIGH)** `GameSourcesTabView.swift:20` — view owns emulator table + 2 directory tables + detail fields + modal + 3× data source/delegate. EmulatorListSection, MediaDirectoriesSection, ArtworkDirectoriesSection.
- [x] **(HIGH)** `PreferencesWindowController.swift:245` — buildConfig scrapes 4 tabs, paths, 3 validators, bookkeeping, normalization. Typed draft per tab + PreferencesConfigBuilder.
- [x] **(HIGH)** `GameSourcesTabView.swift:493` — 3 delegate methods branch on tableView === identity. Per-table data source/delegate or descriptor.
- [x] **(MED)** `GameInfoPanelController.swift:60` — present() 57 lines. populateHeader/populateYearGenre/populateControllers/rebuildMappingRows.
- [ ] **(MED)** `GameGridViewController.swift:21` — naked Bool light-gun flag + launchLightGuns wrapper. LaunchMode enum.
- [x] **(MED)** `GameGridViewController.swift:179` — double-click closure duplicates launchSelected. One launch(_ game:) for all 3 call paths.
- [x] **(MED)** `PreferencesModel.swift:147` — mameMappingsConfig: 6 positional unlabeled strings; transposition compiles. Typed draft keyed by ControllerKind.
- [x] **(MED)** `GameInfoPanelController.swift:292` — saveMapping re-implements pair validation, beeps + reverts silently. Shared validation, display ValidationError.
- [x] **(MED)** `GameSourcesTabView.swift:280` — addEmulator ~75 lines, fields parked in weak instance state. AddSourceSheetController returning EmulatorConfig.
- [x] **(MED)** `FilterSidebarView.swift:71` — filter omits search though view owns search field; caller must remember. One currentFilter API.
- [x] **(MED)** `FeaturesTabView.swift:195` — 13 primitive getters (8 raw Strings) as untyped DTO. Typed FeaturesDraft validated via PreferencesModel.
- [x] **(MED)** `GameInfoPanelController.swift:277` — controlTextDidEndEditing dispatches on field identity + linear scan (GameSourcesTabView.handleFieldChange same). Per-field handlers keyed by identifier.
- [x] **(MED)** `FilterChipView.swift:228` — pageScroll drops intentional second press within 0.12s. Coalesce at cabinet input merge; pageScroll always scrolls.
- [x] **(MED)** `LibraryViewController.swift:45` — registers observer, base tearDown removes it; forget = leak. Token in registering class.
- [x] **(MED)** `LibraryViewController.swift:202` — updateStatus fires onSelectionChange; applyFilter bypasses selectionDidChange + subclass override. Pure rendering; callback only from selectionDidChange.
- [x] **(MED)** `GameCellView.swift:27` — loadView ~60 lines, 5 subviews, ~20 constraints. makeArtworkView/makeLabels/makeBadges.
- [x] **(LOW)** `SetupWizardWindowController.swift:182` — "mame" hardcoded 3 places while other backends from knownBackends. Capability on registry entry.
- [x] **(LOW)** `FeaturesTabView.swift:222` — Int(...) ?? 0 calibrates screen 0 on invalid input while save rejects. Validate via PreferencesModel or disable button.

---

# Second pass — 2026-12-10 · commit c7aa281 · ~23.5k LOC source, ~6.6k LOC tests

All 67 unchecked items above re-verified against current code: every one STILL-OPEN (line numbers above are stale; search by symbol). Items below are new. `(v)` = spot-checked in source by the lead reviewer; the rest were read by one reviewer only. `(unverified)` = needs hardware or a run to confirm.

Notes on the items checked off above:
- MultiCursorController split is only partly real: `CursorDeviceTracker` (644-line file) is the old god class minus three small collaborators and has no tests.
- `addDevice ~110 lines` not fixed: `CursorDeviceTracker.addDevice` 95 lines, `HIDGamepadSource.addDevice` 98.
- PID centralisation holds inside the app target only; other targets keep their own tables (see below).
- `HIDDeviceSession` exists and is used by all five clients, but IOHIDManager lifecycle is still pasted five times.

## Real bugs (fix first)

- [x] **(HIGH)** (v) `PreferencesWindowController.swift:299` — `buildConfig()` builds `AppConfig` without `gunCalibration:`; every Apply & Save erases saved aim calibration. Start from `savedConfig`, overwrite edited fields only.
- [x] **(HIGH)** (v) `AppDelegate.swift:423` — first-run calibration `onCancel` calls `toggleCabinet()`, which reopens calibration while `gunCalibration == nil`. Esc can never skip into cabinet mode. Call `cabinetController?.toggle()` directly.
- [x] **(HIGH)** (v) `AppDelegate.swift:637,652` — Sinden toggles use `config.sindenBorder ?? SindenBorderConfig()` (default `enabled: true`) then toggle; from nil the first toggle yields false, nothing happens. Use `SindenBorderConfig(enabled: false)` in one shared `setSindenEnabled()`.
- [x] **(HIGH)** (v) `MAMEMetadataStore.swift:237` — `FileHandle(forWritingTo:)` throws when file is missing and nothing creates it; `-listxml`/`-listsoftware` fail on every cold cache; early returns leave spawned MAME running. Create file first, terminate child on error paths, add cold-cache test.
- [x] **(HIGH)** (v) `AppConfig.swift:566` — `save()` writes to `paths.supportDirectory`, `AppConfig.load()` (AppDelegate.swift:35) always reads default paths. Relocating the support directory loses all later settings on relaunch. Fixed bootstrap location or pointer file.
- [x] **(HIGH)** (v) `ArtworkFetcher.swift:114` — RetroArch shortNames contain `/` (`"\(console.key)/\(label)"`); only `artwork/<emulatorID>` is created, write fails, thumbnail re-downloaded every scan and never shown. Create the file's parent directory.
- [x] **(HIGH)** (v) `OmniEmuGunWatchdog/main.swift:203` — `IOServiceAddMatchingNotification` fills `matchNotification`, code drains a local `iterator = 0`. Already-attached guns never seeded, notification never armed. Call `matchCallback(nil, matchNotification)`.
- [x] **(HIGH)** (v) `CursorDeviceTracker.swift:611` — `pinCursorIfNeeded` compares the constant pin point with `lastPinPoint` (reset only in `stop()`); warps once per `start()`, never again. Compare against live cursor location.
- [x] **(HIGH)** (v) `CalibrationOverlayController.swift:232` — failed `session.save()` still inserts into `completedPIDs`; status reads calibrated and saved=1 is posted. Mark completed only on success.
- [x] **(HIGH)** `DuckStationGameDB.swift:54` — prefix fallback returns first Dictionary hit (random order per process); doc says nil when ambiguous. Region-less title resolves to a different serial per run, and that serial keys the per-game gun settings file. Return only when exactly one match.
- [x] **(MED)** (v) `GunCalibrationClient.swift:39` — `forwardEscape()` installed even when `launchHelper` fails; monitor only removed by `helperClosed`, so Esc is swallowed for the rest of the session. Install after `process.run()` succeeds.
- [x] **(MED)** (v) `RebindCaptureSession.swift:104` — `guard value != 0` precedes the hat case, hat position 0 (up) can never be captured. Same copy in `GunButtonProbe/main.swift:223`. One shared decoder, release filter per usage page.
- [x] **(MED)** `AppDelegate.swift:509` — `apply()` rebuilds RecoilService by copy-paste from `finishLaunching` and drops `onSessionChanged`; gun serial no longer suspended on MAME session after a prefs save. One `makeRecoilService()`.
- [x] **(MED)** `PreferencesWindowController.swift:93` — Calibrate buttons `orderOut` the window, bypassing the dirty prompt; next `show` reloads saved config and discards unsaved edits.
- [x] **(MED)** `GunCalibrationWindowController.swift:227` — `complete()` defers `onFinish` 2 s with escape monitor live; Esc fires `onCancel` then `onFinish`. Remove monitor in `complete()` or guard `cancel()`.
- [x] **(MED)** `PreferencesModel.swift:109,131` — unchecked recoil/Sinden returns nil, discarding gunSlots, serial paths, host/port, thickness. Keep existing with `enabled = false`.
- [x] **(MED)** `RecoilService.swift:173` + `GunSerialController.swift:167` — duplicated single-pass player-slot assignment; unmapped earlier gun takes player 1 and bumps the gun whose PID maps to 1. Two-pass `PlayerSlotAssigner`, unit-tested.
- [x] **(MED)** `GunSerialController.swift:106` — one suspend flag shared by three owners; first `resume()` from any owner reopens ports. Count suspensions or keep reason tokens.
- [x] **(MED)** `CursorDeviceTracker.swift:124` — `unregister`/`stop` do not wait for the poll queue; a tick can call `IOHIDDeviceGetValue` while main closes the device. `queue.sync` or read under the lock.
- [x] **(MED)** `PCSX2Provider.swift:100`, `DuckStationProvider.swift:87` — `LightGunCatalog.isLightGun` given file name, not resolved title; serial-named ISOs never flagged. Compute title first (RPCS3Provider already does).
- [x] **(MED)** `OmniEmuGunWatchdog/main.swift:127` — `try? pgrep.run()` then `waitUntilExit()` raises if launch failed; `pgrep -f gunwarp` is a substring match on any argv, from a root daemon. Match exact executable, handle the error.
- [x] **(MED)** `AppConfig.swift:628` — comment promises per-key fallback, but scalar keys and `gunCalibration` use throwing `decodeIfPresent`; one mistyped value quarantines the whole file. One lenient-decode helper with logging.
- [x] **(LOW)** `GunButtonProbe/main.swift:148` — empty input line traps on `parts[0]`. `parts.first ?? ""`.
- [x] **(LOW)** `DiscMetadataReader.swift:132` — `directoryRecord` breaks on zero-length record; ISO9660 pads sector tails, SYSTEM.CNF in a later sector missed. (unverified)
- [x] **(LOW)** `LibraryViewController.swift:220` — `gunModeToggled` wired to no control; `lightGunMode` always false. Delete or wire.

## Side effects on user files

- [ ] **(HIGH)** (v) `PCSX2Provider.swift:66` — `init` runs `gunConfigWriter.install()` + `controllerDBWriter.install()`: rewrites the user's PCSX2.ini USB sections and controller DB on every provider construction; `prepareForLaunch` repeats it regardless of `lightGuns`. Explicit install step in composition root, gated on gun mode.
- [ ] **(HIGH)** (v) `PCSX2GunConfig.swift:52` — `restore()` called only from tests; user's USB sections replaced permanently, backup goes stale. Call it on gun-mode-off, or drop the undo claim.
- [x] **(HIGH)** (v) `project.yml:197` — test bundle hosted in OmniEmu.app, no XCTest guard in `main.swift`: every test run boots the real app, loads real config, sends HID feature reports, rewrites real PCSX2.ini, may submit the system-extension activation. Host-less core library, or early exit under `XCTestConfigurationFilePath`.
- [x] **(LOW)** `PCSX2ControllerDB.swift:60`, `PCSX2GunConfig.swift:104` — `readText` collapses missing/unreadable/non-UTF-8; non-UTF-8 controller DB is overwritten. Distinguish; refuse to overwrite on decode failure.
- [x] **(LOW)** `INISectionEditor.swift:48` — comment says other lines untouched; CRLF rewritten as LF, trailing newline forced.

## DriverKit extension (OmniEmuGunHID)

- [x] **(HIGH)** `OmniEmuGunHIDRoot.cpp:25,118` — `gRegistry`/`gCalibration` unsynchronised globals; each IOService has its own queue, so Start/Stop/handleReport/setReport interleave. IOLock or one shared dispatch queue; registry owned by Root.
- [x] **(HIGH)** `OmniEmuGunRealDevice.cpp:201,174` — any instance's Stop or failed Start releases the slot's shared mouse/stick/pad while another instance may be in `sendReport`. Use-after-release. Release only from owner, under the lock.
- [ ] **(HIGH)** `OmniEmuGunRealDevice.cpp:24,349` — merged input state (`lastX/Y`, buttons, hat) is per instance; if keyboard report arrives on another interface it forwards aim (0,0). Move merged state into shared slot. (unverified; keyboard forwarding untested on cabinet)
- [x] **(MED)** `OmniEmuGunRealDevice.cpp:378` — comment says scale X and Y on own maxima (1023/767); both divide by 1023. Named constants, make code or comment true.
- [x] **(MED)** `OmniEmuGunRealDevice.cpp:132` — `Start` returns success with no LocationID: service attached, every report swallowed. Unchecked `kern_return_t` in SearchProperty, GetLength, RegisterService, handleReport; `setReport` always succeeds. Fail Start; check results.
- [x] **(MED)** `OmniEmuGunHIDRoot.cpp:99` — third location reuses slot 0, the outcome the comment at 82 says must never happen. Return invalid slot, fail Start.
- [x] **(MED)** `OmniEmuGunHIDVirtualDevice.cpp:154` — `newDeviceDescription` 110 lines, create/set/release triplet ×12, nested ternaries treat every slot ≠ 1 as 2. `setNumber`/`setString` helpers + constexpr identity table.
- [x] **(MED)** `OmniEmuGunHIDRoot.cpp:89` — magic numbers: PIDs as decimal 22352/22353, slot count 2, 4095, 1023, report ids, 0x0200; `kGunStickReportSize` unused. constexpr names in `OmniEmuGunHIDShared.h`.
- [ ] **(LOW)** `OmniEmuGunRealDevice.cpp:67` — registry prototypes redeclared by hand in .cpp; three buffer allocations per report at 125 Hz; debug logging left in `handleReport`; stale "user client" comments in the .iig files.

## One source of truth for gun identity

- [x] **(HIGH)** `GunWatchdogCore.swift:17` — physical PID set copied (comment calls 0x5750/51 "classic"; GunHardware says Reaper); `RetroShooterCalibration.swift:10` has a third, different table; dext Root.cpp:89 and Info.plist a fourth and fifth; `gun-watchdog.sh:15` uses product-name grep. Vendor 0x0483 declared or inlined in 8 Swift files. Virtual PID recomputed at `GunSDLIdentity.swift:47`. `firstGamePadNumber = 9` linked to dext header by comment only. One dependency-free GunIdentity module + shared C header (or a test asserting Info.plist/header/Swift agree).
- [x] **(MED)** `GunHardware.swift:46` — new gun = edit enum, PID set, `classify`, `displayName`, `isPhysicalGun`, `productPlayer`; `retroShooterPIDs` empty so `.retroShooter` unreachable; no vendor check. Table of `GunDescriptor(vid, pid, model, player, isVirtual)`.
- [ ] **(MED)** `GunSerialController.swift:230` — three competing player-identity sources (productPlayer injected, DIP classifier preferred in code, docs say persisted switch). One PlayerIdentity policy, injected.
- [x] **(LOW)** `project.yml:63` — dependency direction clean, but GunCalibrationLib is a grab-bag (hardware model, prefs copy, HID support, IPC, helper service) and the other libs cannot see `GunModel`. Split GunIdentity / GunHID / GunCalibrationIPC.
- [x] **(LOW)** `GunAimFit.swift:50` — 4095 axis range repeated in five places; Escape keyCode 53 literal in five.

## SRP, DIP, OCP, DRY — new code

- [x] **(HIGH)** `CursorDeviceTracker.swift:180` — still six reasons to change (HID lifecycle, attach filter, element parsing, axis normalising, arming, key routing, pinning, publishing). Extract PointerDeviceClassifier, AxisNormalizer, CursorPinner, HID monitor protocol.
- [x] **(HIGH)** `CursorDeviceTracker.swift:283` — IOHIDManager create/match/schedule/open/close pasted in HIDGamepadSource:89, RebindCaptureSession:19, CalibrationOverlayController:540, GunButtonProbe:36; open-failure handling differs in each. `HIDDeviceMonitor` in HIDSupport.swift.
- [x] **(MED)** `CursorDeviceTracker.swift:531` — `handleValue` X/Y branches copy-paste, raw usage numbers; `applyAxis` 7 params with two flags and an unreachable branch at 639. `Axis` struct.
- [ ] **(MED)** `CalibrationOverlayController.swift:18` — window controller holds calibration state machine + copy, constructs `GunTriggerMonitor()` and starts HID in `init`; six types in one file. Pure CalibrationFlow + injected trigger source.
- [ ] **(MED)** `CalibrationOverlayController.swift:577` — PID-only filter, no location dedupe (possible double shots, unverified); `isPhysicalGun` gate hides PIDs the backend supports. Gate on `registry.backend(...) != nil`.
- [x] **(MED)** `DuckStationGunConfig.swift:16` / `PCSX2GunConfig.swift:23` — two writers, no shared abstraction, opposite lifecycles, GunCon binding table duplicated. `EmulatorGunConfigurator` protocol + shared binding table.
- [x] **(MED)** `DuckStationProvider.swift:21` — `DuckStationGunConfigWriter()` hard-wired, ignores injected `fs`; MAMEProvider:98 calls `FallbackBezelGenerator.ensure`/`MAMECtrlrConfig.ensure` without `fs`.
- [x] **(MED)** `ReaperBindingConfig.swift:120` — target catalogs offered for PlayStation/RetroArch backends that nothing reads; user choices there do nothing. Hide until consumed; catalog on backend descriptor.
- [x] **(MED)** `MAMECtrlrConfig.swift:150` — `lightGunPorts` ~100 lines, four nested functions switching on control-id strings and magic button numbers mirroring the dext by comment. Typed data on `GunControl`.
- [x] **(MED)** `EmulatorProviderFactory.swift:46` — backend id strings still repeated in each provider, GunTargetCatalog, EmulatorDetector.specs, AppConfig migrations; `Dependencies` carries five MAME-only fields to every backend. `BackendID` enum, one descriptor.
- [x] **(MED)** `DuckStationGameDB.swift:10` — one class does SQLite genre lookup and YAML serial index, bypasses FileSystem, parses ~5 MB YAML on main actor, leaks handle on failed open, folds with `Locale.current`.
- [x] **(MED)** `ProcessGameLauncher.swift:61` — shared launcher hard-wires gun controller config + HIDAPI hint into every backend's environment. Environment decorators from composition root.
- [x] **(MED)** `AppConfig.swift:507` — `makeDefault` calls `EmulatorDetector` directly, ignoring detectors injected into `load()`.
- [x] **(MED)** `RetroArchProvider.swift:126` — `Data(contentsOf:)` bypasses injected `fs`; `RetroArchDatabase.genre` does up to three linear scans per playlist item on main actor.
- [ ] **(MED)** `AppDelegate.swift:191` — daemon/watchdog start only at launch; `apply()` ignores `gunDaemonEnabled` change; `GunWatchdogService` is a static on concrete SMAppService, no unregister, failure only to os_log.
- [x] **(MED)** `AppDelegate.swift:409` — calibration save failure logged then `apply()` runs and logs saved; `apply()` always rescans the library.
- [x] **(MED)** `ControllersTabView.swift:613` — view constructs `RebindCaptureSession()`; branches on `"mame"` literal at 51, 203, 414, 539.
- [x] **(MED)** `GameLibrary.swift:29` — whole-scan timeout 30 s vs one provider's 180 s watchdog; on timeout all providers' results dropped. Per-provider timeout keeping partial results. (unverified that cold listxml exceeds 30 s)
- [ ] **(MED)** `RetroShooterLink.swift:27` — `Thread.sleep` 10 ms per symbol on main actor (~0.2 s frozen UI per shot); `io_service_t` from locator never released.
- [ ] **(MED)** `SystemCursorTracker.swift:50` — `NSCursor.hide()` on every mouse event vs single `unhide()` on exit. Hide once behind a flag. (runtime effect unverified)
- [x] **(MED)** `GunPlayerClassifier.swift:37` — every distinctive key press writes JSON synchronously on main actor even when unchanged. Save on change, behind a protocol.
- [ ] **(LOW)** `GunScanner.swift:83` — re-implements IOHIDDeviceInfo accessors; static enum on IOKit with flag argument, no seam.
- [x] **(LOW)** `GamepadController.swift:19` — constructs both sources concretely though `GamepadSource` protocol exists; `isAttached` written never read.
- [ ] **(LOW)** `EmulatorProviderFactory.swift:127` — nonisolated `configuredConsoles` uses `MainActor.assumeIsolated`; off-main call traps at runtime.
- [ ] **(LOW)** Stale comments: `RecoilService.swift:146` (doc paragraph twice), `RS3ReaperDriver.swift:9` (wrong PIDs), `GunCalibrationWindowController.swift:12,39` (four targets vs five), `CabinetPanelSceneView.swift:19` (non-existent `panelControlRects`), `DiscMetadataReader.swift:32` (regex rejects the documented form), `SystemCursorTracker.swift:91` (`clearArmed`/`disarm` identical).

## Tests (F.I.R.S.T.)

- [x] **(HIGH)** `RecoilServiceIntegrationTests.swift:93` — binds fixed TCP port 8123, wall-clock script delays, 5 s waits on status strings. Drive through `FakeOutputSession`; at most one socket test on port 0 in a separate plan.
- [x] **(MED)** `MAMELauncherShimTests.swift:115` — real filesystem, shared fixed path `$TMPDIR/OmniEmuLaunchShims/hotd.zip`, cleanup not in `defer`.
- [x] **(MED)** Real filesystem where `FileSystem` seam exists: PCSX2GunConfigTests:25, PCSX2ControllerDBTests:10, DuckStationGunConfigTests:64, MAMECtrlrConfigTests:7, DiscSubfolderScanTests:7, GameLibraryAvailabilityTests:46 (temp dir never removed), FallbackBezelGeneratorTests:9.
- [ ] **(MED)** Fixtures: `FakeFS` lives inside EmulatorSupportTests.swift:145; `FakeSerialPort` defined twice; `GameDefinition` factory re-implemented in 9 files. `TestSupport/` with shared fakes and `GameDefinition.fixture(...)`.
- [ ] **(MED)** One concept per test: 10–14 unrelated assertions in GameInfoOverridesTests `testApplyingOverrides`, GameFacetTests `testGenreBuckets`, PreferencesTests `testMAMEMappingsConfigParsing`, DuckStationGunConfigTests, PCSX2GunConfigTests, MAMECtrlrConfigTests.
- [ ] **(MED)** Tests reach statics that exist only for tests (`PCSX2Provider.prettify`, `launchImage`, `gamepadEnvironment`, `gunConBody`); no test of `ProcessGameLauncher.launch` ordering, providers' `buildGames`, `EmulatorProviderFactory.make`. FallbackBezelGeneratorTests:20 assertion near-vacuous.
- [ ] **(MED)** 48 of 52 test files `@testable import OmniEmu` because domain logic is compiled into the app target; the three gun libs have no test target of their own. Extract AppKit-free `OmniEmuCore` with host-less tests.
- [ ] **(MED)** No tests at all: CursorDeviceTracker, MAMEMetadataStore, HIDGamepadSource, ArtworkFetcher, `ArtworkResolver.invalidate`, SindenWindowFitter, HIDSupport, RebindCaptureSession, TriggerBroker, GunPlayerClassifier, GunPlayerStore, CorruptFileQuarantine, GameLaunchService, ProcessLauncherImpl, GunCalibrationClient, OmniEmuGunWatchdog/main.swift, CalibrationOverlayController, CalibratorCLI, RecoilOutputRouter, AmmoTracker, and the dext's pure functions (`OmniEmuGunCalibrateAxis`, `decodeKeyboardReport`, hat mapping, slot assignment).
