import XCTest
@testable import OmniEmu

/// Records every action a session sends; never touches real hardware.
private final class FakeGun: LightGunDevice {
    let descriptor: GunDeviceDescriptor
    let capabilities: Set<RecoilCapability>
    private(set) var opened = false
    private(set) var closed = false
    private(set) var actions: [GunAction] = []
    private(set) var rawWrites: [[UInt8]] = []
    var openError: Error?
    var performError: Error?

    init(_ name: String, capabilities: Set<RecoilCapability>, playerIndex: Int = 0) {
        self.descriptor = GunDeviceDescriptor(
            driverTypeID: "fake",
            serialPath: name,
            vendorID: 0,
            productID: 0,
            locationID: 0,
            playerLabel: playerIndex == 0 ? "" : "P\(playerIndex)",
            playerIndex: playerIndex
        )
        self.capabilities = capabilities
    }

    func open() throws {
        if let openError { throw openError }
        opened = true
    }

    func perform(_ action: GunAction) throws {
        if let performError { throw performError }
        actions.append(action)
    }

    func sendRaw(_ bytes: [UInt8]) throws {
        rawWrites.append(bytes)
    }

    func close() {
        closed = true
        opened = false
    }
}

final class RecoilSessionTests: XCTestCase {
    private var logLines: [String] = []

    /// RS3-like: recoil carries ammo, has slide + rumble + screen mode.
    private let reaperCapabilities: Set<RecoilCapability> = [.recoil, .ammoInRecoil, .slideControl, .rumble, .screenMode]
    /// GUN4IR-like: plain recoil + separate LED display + rumble.
    private let openfireCapabilities: Set<RecoilCapability> = [.recoil, .ammoLED, .rumble]

    private func makeSession(guns: [LightGunDevice], ini: MAMEHookerINI? = nil, screenMode: GunAction? = nil) -> RecoilSession {
        logLines = []
        return RecoilSession(gameName: "opwolf", guns: guns, ini: ini, screenMode: screenMode) { [weak self] in
            self?.logLines.append($0)
        }
    }

    // MARK: - Lifecycle

    func testBeginOpensGunsAndEntersControlMode() {
        let gun = FakeGun("/dev/cu.fake1", capabilities: reaperCapabilities)
        makeSession(guns: [gun]).begin()
        XCTAssertTrue(gun.opened)
        XCTAssertEqual(gun.actions.first, .enterControlMode)
    }

    func testBeginSendsScreenModeOnlyToCapableGuns() {
        let reaper = FakeGun("/dev/cu.reaper", capabilities: reaperCapabilities)
        let gun4ir = FakeGun("/dev/cu.gun4ir", capabilities: openfireCapabilities)
        makeSession(guns: [reaper, gun4ir], screenMode: .screen4x3).begin()
        XCTAssertEqual(reaper.actions, [.enterControlMode, .screen4x3])
        XCTAssertEqual(gun4ir.actions, [.enterControlMode])
    }

    func testBeginFailureLogsAndKeepsGoing() {
        let broken = FakeGun("/dev/cu.broken", capabilities: reaperCapabilities)
        broken.openError = RecoilError.serialOpenFailed(path: "/dev/cu.broken", errno: 2)
        let good = FakeGun("/dev/cu.good", capabilities: reaperCapabilities)
        let session = makeSession(guns: [broken, good])
        session.begin()
        XCTAssertTrue(good.opened)
        XCTAssertTrue(logLines.contains { $0.contains("/dev/cu.broken") })
        // Actions to the broken gun are dropped silently.
        session.handleOutput(name: "P1_Gun_Recoil", value: 1)
        XCTAssertTrue(broken.actions.isEmpty)
    }

    func testBeginClosesPortWhenControlModeFailsAfterOpen() {
        let gun = FakeGun("/dev/cu.fake1", capabilities: reaperCapabilities)
        gun.performError = RecoilError.serialWriteFailed(errno: 5)
        makeSession(guns: [gun]).begin()
        // open() succeeded, then enterControlMode threw: the port must be closed.
        XCTAssertTrue(gun.closed)
        XCTAssertTrue(gun.actions.isEmpty)
        XCTAssertTrue(logLines.contains { $0.contains("/dev/cu.fake1") })
    }

    func testEndExitsControlModeAndCloses() {
        let gun = FakeGun("/dev/cu.fake1", capabilities: reaperCapabilities)
        let session = makeSession(guns: [gun])
        session.begin()
        session.end()
        XCTAssertEqual(gun.actions.last, .exitControlMode)
        XCTAssertTrue(gun.closed)
    }

    // MARK: - Built-in recoil behavior

    func testAmmoInRecoilGunDecrementsAndHoldsSlideWhenEmpty() {
        let gun = FakeGun("/dev/cu.fake1", capabilities: reaperCapabilities)
        let session = makeSession(guns: [gun])
        session.begin()

        for _ in 1...4 {
            session.handleOutput(name: "P1_Gun_Recoil", value: 1)
            session.handleOutput(name: "P1_Gun_Recoil", value: 0)
        }
        // Fifth shot empties the clip: slide holds back instead of recoil.
        session.handleOutput(name: "P1_Gun_Recoil", value: 1)
        session.handleOutput(name: "P1_Gun_Recoil", value: 0)

        XCTAssertEqual(gun.actions, [
            .enterControlMode,
            .recoil(ammo: 4),
            .recoil(ammo: 3),
            .recoil(ammo: 2),
            .recoil(ammo: 1),
            .slideHold,
        ])
    }

    func testAmmoLEDGunSplitsRecoilAndDisplay() {
        let gun = FakeGun("/dev/cu.fake1", capabilities: openfireCapabilities)
        let session = makeSession(guns: [gun])
        session.begin()
        session.handleOutput(name: "P1_Gun_Recoil", value: 1)
        session.handleOutput(name: "P1_Gun_Recoil", value: 0)
        XCTAssertEqual(gun.actions, [
            .enterControlMode,
            .recoil(ammo: nil),
            .ledAmmo(4),
        ])
        // Empty clip: no slide, LED shows zero, gun keeps firing.
        for _ in 1...4 {
            session.handleOutput(name: "P1_Gun_Recoil", value: 1)
            session.handleOutput(name: "P1_Gun_Recoil", value: 0)
        }
        XCTAssertEqual(gun.actions.suffix(2), [.recoil(ammo: nil), .ledAmmo(0)])
        XCTAssertFalse(gun.actions.contains(.slideHold))
    }

    func testRisingEdgeOnlyFiresOnce() {
        let gun = FakeGun("/dev/cu.fake1", capabilities: reaperCapabilities)
        let session = makeSession(guns: [gun])
        session.begin()
        session.handleOutput(name: "P1_Gun_Recoil", value: 1)
        session.handleOutput(name: "P1_Gun_Recoil", value: 1)
        XCTAssertEqual(gun.actions, [.enterControlMode, .recoil(ammo: 4)])
    }

    func testReloadOutputDrivesSlideOrLEDPerCapability() {
        let reaper = FakeGun("/dev/cu.reaper", capabilities: reaperCapabilities)
        let gun4ir = FakeGun("/dev/cu.gun4ir", capabilities: openfireCapabilities)
        let session = makeSession(guns: [reaper, gun4ir])
        session.begin()

        session.handleOutput(name: "P1_Reload", value: 1)
        session.handleOutput(name: "P1_Gun_Recoil", value: 0) // unrelated, ignored
        session.handleOutput(name: "P1_Reload", value: 0)
        XCTAssertEqual(reaper.actions, [.enterControlMode, .slideHold, .slideReturn])
        XCTAssertEqual(gun4ir.actions, [.enterControlMode])
    }

    func testAmmoOutputDrivesRecoilAndSuppressesRecoilOutput() {
        let gun = FakeGun("/dev/cu.fake1", capabilities: reaperCapabilities)
        let session = makeSession(guns: [gun])
        session.begin()
        session.handleOutput(name: "P1_Ammo", value: 4)
        session.handleOutput(name: "P1_Ammo", value: 3)
        // A recoil output must not double-fire when ammo drives the gun.
        session.handleOutput(name: "P1_Gun_Recoil", value: 1)
        XCTAssertEqual(gun.actions, [
            .enterControlMode,
            .recoil(ammo: 4),
            .recoil(ammo: 3),
        ])
        // Empty clip holds the slide.
        session.handleOutput(name: "P1_Ammo", value: 0)
        XCTAssertEqual(gun.actions.last, .slideHold)
    }

    func testDamageOutputRumbles() {
        let gun = FakeGun("/dev/cu.fake1", capabilities: reaperCapabilities)
        let session = makeSession(guns: [gun])
        session.begin()
        session.handleOutput(name: "P1_Damage", value: 1)
        session.handleOutput(name: "P1_Damage", value: 1) // no change, ignored
        XCTAssertEqual(gun.actions, [.enterControlMode, .rumble])
    }

    func testMixedBrandsRoutePerPlayer() {
        let reaper = FakeGun("/dev/cu.reaper", capabilities: reaperCapabilities)
        let gun4ir = FakeGun("/dev/cu.gun4ir", capabilities: openfireCapabilities)
        let session = makeSession(guns: [reaper, gun4ir])
        session.begin()

        session.handleOutput(name: "P1_Gun_Recoil", value: 1)
        session.handleOutput(name: "P2_Gun_Recoil", value: 1)

        XCTAssertEqual(reaper.actions, [.enterControlMode, .recoil(ammo: 4)])
        XCTAssertEqual(gun4ir.actions, [.enterControlMode, .recoil(ammo: nil), .ledAmmo(4)])
    }

    func testRoutingUsesExplicitPlayerIndexAndSupportsP3() {
        let p1 = FakeGun("/dev/cu.p1", capabilities: reaperCapabilities, playerIndex: 1)
        let p2 = FakeGun("/dev/cu.p2", capabilities: reaperCapabilities, playerIndex: 2)
        let p3 = FakeGun("/dev/cu.p3", capabilities: reaperCapabilities, playerIndex: 3)
        // Deliberately out of list order: identity must win over position.
        let session = makeSession(guns: [p3, p1, p2])
        session.begin()

        session.handleOutput(name: "P3_Gun_Recoil", value: 1)

        XCTAssertEqual(p3.actions, [.enterControlMode, .recoil(ammo: 4)])
        XCTAssertEqual(p1.actions, [.enterControlMode])
        XCTAssertEqual(p2.actions, [.enterControlMode])
    }

    // MARK: - INI rules

    func testINIRuleTakesPrecedenceAndUsesPortNumbers() throws {
        let gun1 = FakeGun("/dev/cu.p1", capabilities: reaperCapabilities)
        let gun2 = FakeGun("/dev/cu.p2", capabilities: reaperCapabilities)
        let ini = try XCTUnwrap(MAMEHookerINIParser.parse("""
        [General]
        MameStart=cmw1 ZW
        MameStop=cmw1 ZX,cmc1
        [Output]
        P1_Gun_Recoil=cmw2 Z0|cmw2 Z5
        """))
        let session = makeSession(guns: [gun1, gun2], ini: ini)
        session.begin()
        // MameStart ran on port 1 after the guns were armed.
        XCTAssertTrue(gun1.opened)
        XCTAssertEqual(gun1.rawWrites, [Array("ZW".utf8)])

        session.handleOutput(name: "P1_Gun_Recoil", value: 1)
        session.handleOutput(name: "P1_Gun_Recoil", value: 0)
        XCTAssertEqual(gun2.rawWrites, [Array("Z5".utf8), Array("Z0".utf8)])

        session.end()
        // MameStop: ZX wrote to port 1, cmc1 closed it.
        XCTAssertEqual(gun1.rawWrites.last, Array("ZX".utf8))
        XCTAssertTrue(gun1.closed)
    }

    func testINIRuleWithoutPipeFiresWithStateSubstitution() throws {
        let gun = FakeGun("/dev/cu.p1", capabilities: reaperCapabilities)
        let ini = try XCTUnwrap(MAMEHookerINIParser.parse("[Output]\nP1_Ammo=cmw1 Z%s%\n"))
        let session = makeSession(guns: [gun], ini: ini)
        session.begin()
        session.handleOutput(name: "P1_Ammo", value: 3)
        XCTAssertEqual(gun.rawWrites, [Array("Z3".utf8)])
    }

    func testINIRuleWithMAMEHookerSpacedSyntax() throws {
        let gun1 = FakeGun("/dev/cu.p1", capabilities: openfireCapabilities)
        let gun2 = FakeGun("/dev/cu.p2", capabilities: openfireCapabilities)
        let ini = try XCTUnwrap(MAMEHookerINIParser.parse("""
        [General]
        MameStart=cmo 1 baud=9600_parity=N_data=8_stop=1, cmw 1 S
        MameStop=cmw 1 E, cmc 1
        [Output]
        P1_CtmRecoil=cmw 1 F0x%s%
        """))
        let session = makeSession(guns: [gun1, gun2], ini: ini)
        session.begin()
        XCTAssertTrue(gun1.opened)
        XCTAssertEqual(gun1.rawWrites, [Array("S".utf8)])

        session.handleOutput(name: "P1_CtmRecoil", value: 1)
        XCTAssertEqual(gun1.rawWrites, [Array("S".utf8), Array("F0x1".utf8)])
    }

    // MARK: - Action parsing

    func testParseActionAcceptsCompactAndSpacedForms() throws {
        let compact = try XCTUnwrap(RecoilSession.parseAction("cmw1 Z5"))
        XCTAssertEqual(compact.prefix, "cmw")
        XCTAssertEqual(compact.port, 1)
        XCTAssertEqual(compact.payload, "Z5")

        let spaced = try XCTUnwrap(RecoilSession.parseAction("cmw 2 F0x2x1"))
        XCTAssertEqual(spaced.prefix, "cmw")
        XCTAssertEqual(spaced.port, 2)
        XCTAssertEqual(spaced.payload, "F0x2x1")

        let open = try XCTUnwrap(RecoilSession.parseAction("cmo 1 baud=9600_parity=N_data=8_stop=1"))
        XCTAssertEqual(open.prefix, "cmo")
        XCTAssertEqual(open.port, 1)
        XCTAssertEqual(open.payload, "baud=9600_parity=N_data=8_stop=1")

        let close = try XCTUnwrap(RecoilSession.parseAction("cmc2"))
        XCTAssertEqual(close.prefix, "cmc")
        XCTAssertEqual(close.port, 2)
        XCTAssertNil(close.payload)

        XCTAssertNil(RecoilSession.parseAction("lws 1 X"))
        XCTAssertNil(RecoilSession.parseAction("cmwX Z5"))
    }
}
