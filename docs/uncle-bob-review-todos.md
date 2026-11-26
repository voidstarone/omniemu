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
- [ ] **(MED)** `FallbackBezelGenerator.swift:52` — empty Data() written as valid PNG forever on render failure. Data?/throw, skip write, validate non-empty.
- [ ] **(MED)** `PCSX2Provider.swift:46` — sync scan + ISO sector reads on main actor (DuckStation, RPCS3 same); comment claims "cheap". Off main actor or async; drop rationale.
- [ ] **(MED)** `DiscMetadataReader.swift:19` — serial regex + normalize composition duplicated 4×. One matcher parameterized by pattern/grouping.
- [x] **(MED)** `MediaScanner.swift:47` — scan/scanFolders duplicate enumeration + error logging. Shared listDirectory helper.
- [x] **(MED)** `ConsoleCatalog.swift:94` — prettyMachine reimplements GameDefinition.prettySystem. Shared formatting type.
- [x] **(MED)** `ConsoleCatalog.swift:102` — 20-case switch re-encodes machine→libretro pairs. [machine: libretroName] table.
- [ ] **(MED)** `DuckStationGameDB.swift:35` — DB opened + schema probed per game call. Lazy cached connection + prepared statement.
- [ ] **(MED)** `MAMECtrlrConfig.swift:102` — systemSection: 3 same-typed positionals, transposition compiles silently. [MAMEControllerKind: MAMEDeviceAssignment] mapping.
- [x] **(MED)** `MAMELauncher.swift:94` — makeRomShim: hidden activeShim state, FileManager.default bypasses injected FileSystem, cleanup relies on all callbacks. Shim handle + injected FileSystem + one cleanup point.
- [ ] **(MED)** `DuckStationProvider.swift:65` — systemKey/systemTitle literals duplicate Self.console (PCSX2, RPCS3 same). Derive from Self.console.
- [ ] **(MED)** `EmulatorDetector.swift:158` — roots append/filter/rebuild of developer dir; semantics hinge on basename. Explicit bundleRoots + developerRoot.
- [ ] **(MED)** `MAMEInputProbe.swift:92` — readDataToEndOfFile no timeout, exit status unchecked; hang forever or failure as success. Deadline + terminationStatus check.
- [ ] **(LOW)** `PCSX2Provider.swift:100` — prettify shim only used by tests. Point tests at DiscNaming.prettify, delete.

## Library & Config

- [ ] **(HIGH)** (v) `AppConfig.swift:358` — failed try? save ignored, legacy config.json deleted anyway. Data loss. Save with try; delete legacy only after success; log. (Line 313 same pattern.)
- [ ] **(HIGH)** (v) `ArtworkResolver.swift:48` — invalidate key "id:short" never matches cache key "id:short|parent". Downloads invisible until relaunch. Shared key builder or prefix invalidation.
- [ ] **(HIGH)** `GameDefinition.swift:96` — applying round-trips overrides through rawControlType strings; "Joystick" on 6-button game comes back Fight Stick; consoleKey != "arcade" re-adds Gamepad. Stored override set authoritative.
- [ ] **(HIGH)** `AppConfig.swift:368` — finalized does tilde/prune/migrations/detection/rebuild with shared changed out-flag. Split sanitize/migrate/detect, each returns own flag.
- [ ] **(HIGH)** `GameLibrary.swift:135` — loadNext terminal branch does timeout/dedupe/merge/availability/sort/persist/refresh/notify with recursive accumulator. Extract finishScan + scan-state type.
- [ ] **(HIGH)** `AppConfig.swift:573` — one setting = edits to property, CodingKeys, init(from:), encode(to:), makeDefault, 14-arg rebuild; forgotten decode = silent wrong default. Field table / memberwise defaults.
- [ ] **(MED)** `GunPlayerStore.swift:31` — try? everywhere; cannot clear stored players; bypasses FileSystem/quarantine. Inject FileSystem, empty = deletion, log failures.
- [ ] **(MED)** `FilterState.swift:10` — lightGunOnly + emulatorID/systemKey duplicate facets; two representations can diverge. Delete legacy fields.
- [ ] **(MED)** `MAMEControllerMapping.swift:47` — mapped kinds enumerated 3× as switches + constant; drift risk. [ControllerKind: MAMEDeviceAssignment] store, derive mappedKinds.
- [ ] **(MED)** `GameLibrary.swift:7` — 5 reasons to change in 391 lines. Split LibraryCache, ScanCoordinator, LibraryFilter; facade.
- [ ] **(MED)** `ArtworkFetcher.swift:110` — save secretly invalidates + posts untyped NotificationCenter event from detached task. Return URL; caller invalidates/publishes typed port.
- [ ] **(MED)** `AppConfig.swift:553` — Failable discards decode errors silently, never sets changed; broken entries persist. Log per entry, mark changed.
- [ ] **(MED)** `AppPaths.swift:50` — String?? + ?? nil swallows failures, silently redirects persistence; relative paths accepted despite comment. One do/catch, absolute-only.
- [x] **(MED)** `FileSystem.swift:23` — mountedVolumeRoots on protocol extension with FileManager.default; fakes report real mounts. Declare in protocol, implement in DefaultFileSystem.
- [ ] **(MED)** `ArtworkResolver.swift:52` — resolve repeats probe loop for shortName and parentShortName. Extract probe(_:in:).
- [ ] **(MED)** `AppConfig.swift:143` — SindenBorderConfig mixes decodeIfPresent and plain decode; partial config throws, whole section silently discarded. decodeIfPresent everywhere.
- [ ] **(MED)** `MAMEMetadataStore.swift:216` — runMAME: ~80 lines hand-rolled threading (semaphore, DispatchSource, cleanup, success inference). Extract ProcessRunner.
- [ ] **(MED)** `LibraryVolumeTracker.swift:167` — refresh assembles LibraryVolume twice + force unwrap next[$0]!. Derive one record per root, safe lookup.
- [ ] **(MED)** `FavoriteStore.swift:11` — load-decode-normalize-persist scaffolding duplicated 3× (GameInfoOverridesStore.swift:27, MAMEGameMappingStore.swift:15); sync disk writes from @MainActor init. Generic JSONFileStore&lt;T&gt;, defer persistence.
- [ ] **(LOW)** `MAMEControllerMapping.swift:116` — minimumIndex(for:) ignores argument, always 1; doc promises per-kind policy. Delete or implement.

## Cabinet UI & App

- [ ] **(HIGH)** `AppDelegate.swift:56` — finishLaunching() 167 lines mixed levels. Composition root returning LaunchServices; split steps.
- [ ] **(HIGH)** `AppDelegate.swift:4` — AppDelegate owns menus, recoil, Sinden, volumes, calibration, prefs, MAME probe, termination. Coordinators; thin adapter.
- [ ] **(HIGH)** `CabinetWindowController.swift:8` — ~590 lines: window lifecycle + polling + calibration + gamepad + panels + bezels + Sinden. CabinetSessionController split.
- [ ] **(HIGH)** `CabinetPanelSceneView.swift:21` — 1,061-line view: SceneKit graph + projection math + OBJ loading + animations. PanelSceneBuilder, PanelProjection, PanelAnimator.
- [ ] **(HIGH)** `AppDelegate.swift:11` — IUOs valid only after finishLaunching; order enforced by comments/crashes. LaunchServices struct of lets passed explicitly.
- [ ] **(HIGH)** `CabinetBezelView.swift:224` — panelControl(at:) (and selectorHit:246) mutates frame + forces projection inside hit-test. Sync in layout() only; queries read-only.
- [ ] **(HIGH)** `CabinetPanelSceneView.swift:260` — makeProjection() duplicates updateProjection() math (line 994); hand-kept sync or hit rects drift. updateProjection reads makeProjection.
- [ ] **(MED)** `CabinetWindowController.swift:340` — gun-slot + 4095 normalization reimplemented in GunCalibrationWindowController:148/208; calibration and gameplay can disagree. Shared gunSlot/rawToNormalized.
- [ ] **(MED)** `CabinetWindowController.swift:237` — exit()/tearDown() drifted (tearDown omits unhide, resetDpad, systemCursorWindow clear); GunCalibrationWindowController repeats scaffold. GunInputSession start()/stop().
- [ ] **(MED)** `CabinetWindowController.swift:405` — press-coalescing guard hand-written 3× (405/436/558). PressCoalescer value type.
- [ ] **(MED)** `CabinetWindowController.swift:548` — handleGunTrigger 47 lines everything. resolveHit() + per-hit handlers.
- [ ] **(MED)** `CabinetWindowController.swift:38` — GamepadController() + CabinetInputRouter() hard-coded despite 10 injected deps. Inject both.
- [ ] **(MED)** `AppDelegate.swift:417` — apply() NSLogs emulator/screen/path changes it can't honor; saved prefs silently dead until relaunch. Return UnappliedChange list, surface in Preferences.
- [ ] **(MED)** `CabinetFilterViewModel.swift:72` — toggle()/isChecked() both switch FilterFacet.Name. Operations on FilterFacet or table keyed by name.
- [ ] **(MED)** `CabinetInputRouter.swift:11` — actions re-switched outside apply(); .launch/.activateFilterChip/.scrollFilter silently dropped despite "single funnel" doc. Route through apply() or delete action(forGunHit:).
- [ ] **(MED)** `ControllersTabView.swift:216` — device→player assignment rules + copy inside view, untestable. AppKit-free GunDeviceSelection model.
- [ ] **(MED)** `AppDelegate.swift:552` — toggleSindenBorder/toggleManualSindenBorder duplicate persistence; apply() never shows/hides overlay. One setSindenEnabled() for menu/cabinet/apply.
- [ ] **(LOW)** `CabinetLibraryViewController.swift:247` — grid size/spacing (330/286/14) re-hard-coded; insets ignored in column count. Store at install time.
- [ ] **(LOW)** `ControllersTabView.swift:31` — dextActive assigned never read. Delete or use.
- [ ] **(LOW)** `CabinetWindowController.swift:430` — handleSelectorPress doc stale + contradictory. One accurate sentence.

## Library UI, Preferences & Wizard

- [ ] **(HIGH)** (v) `SetupWizardWindowController.swift:330` — checkboxToggled updates only previouslyUnchecked; finishTapped reads stale row.selected. Unchecked emulator still saved. Update rows by id or derive at Finish.
- [ ] **(HIGH)** `SetupWizardWindowController.swift:352` — save failure NSLogged then onComplete/close run; setup silently discarded, wizard re-shows. Present error, return without completing.
- [ ] **(HIGH)** `GameSourcesTabView.swift:20` — view owns emulator table + 2 directory tables + detail fields + modal + 3× data source/delegate. EmulatorListSection, MediaDirectoriesSection, ArtworkDirectoriesSection.
- [ ] **(HIGH)** `PreferencesWindowController.swift:245` — buildConfig scrapes 4 tabs, paths, 3 validators, bookkeeping, normalization. Typed draft per tab + PreferencesConfigBuilder.
- [ ] **(HIGH)** `GameSourcesTabView.swift:493` — 3 delegate methods branch on tableView === identity. Per-table data source/delegate or descriptor.
- [ ] **(MED)** `GameInfoPanelController.swift:60` — present() 57 lines. populateHeader/populateYearGenre/populateControllers/rebuildMappingRows.
- [ ] **(MED)** `GameGridViewController.swift:21` — naked Bool light-gun flag + launchLightGuns wrapper. LaunchMode enum.
- [ ] **(MED)** `GameGridViewController.swift:179` — double-click closure duplicates launchSelected. One launch(_ game:) for all 3 call paths.
- [ ] **(MED)** `PreferencesModel.swift:147` — mameMappingsConfig: 6 positional unlabeled strings; transposition compiles. Typed draft keyed by ControllerKind.
- [ ] **(MED)** `GameInfoPanelController.swift:292` — saveMapping re-implements pair validation, beeps + reverts silently. Shared validation, display ValidationError.
- [ ] **(MED)** `GameSourcesTabView.swift:280` — addEmulator ~75 lines, fields parked in weak instance state. AddSourceSheetController returning EmulatorConfig.
- [ ] **(MED)** `FilterSidebarView.swift:71` — filter omits search though view owns search field; caller must remember. One currentFilter API.
- [ ] **(MED)** `FeaturesTabView.swift:195` — 13 primitive getters (8 raw Strings) as untyped DTO. Typed FeaturesDraft validated via PreferencesModel.
- [ ] **(MED)** `GameInfoPanelController.swift:277` — controlTextDidEndEditing dispatches on field identity + linear scan (GameSourcesTabView.handleFieldChange same). Per-field handlers keyed by identifier.
- [ ] **(MED)** `FilterChipView.swift:228` — pageScroll drops intentional second press within 0.12s. Coalesce at cabinet input merge; pageScroll always scrolls.
- [ ] **(MED)** `LibraryViewController.swift:45` — registers observer, base tearDown removes it; forget = leak. Token in registering class.
- [ ] **(MED)** `LibraryViewController.swift:202` — updateStatus fires onSelectionChange; applyFilter bypasses selectionDidChange + subclass override. Pure rendering; callback only from selectionDidChange.
- [ ] **(MED)** `GameCellView.swift:27` — loadView ~60 lines, 5 subviews, ~20 constraints. makeArtworkView/makeLabels/makeBadges.
- [ ] **(LOW)** `SetupWizardWindowController.swift:182` — "mame" hardcoded 3 places while other backends from knownBackends. Capability on registry entry.
- [ ] **(LOW)** `FeaturesTabView.swift:222` — Int(...) ?? 0 calibrates screen 0 on invalid input while save rejects. Validate via PreferencesModel or disable button.
