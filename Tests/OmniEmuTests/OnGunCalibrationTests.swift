import XCTest
import OnGunCalibrationLib

private final class RecordingLink: RetroShooterLink {
    var sent: [String] = []
    var failNext = false

    func clean() throws { sent.append("clean") }

    func send(_ command: RetroShooterCommand) throws {
        if failNext { throw OnGunCalibrationError("unplugged") }
        sent.append("\(command)")
    }
}

final class RetroShooterSignalEncoderTests: XCTestCase {
    func testEncodingsMatchVendorTool() {
        XCTAssertEqual(RetroShooterSignalEncoder.text(RetroShooterSignalEncoder.clean), "SSSSSSSS")
        XCTAssertEqual(RetroShooterSignalEncoder.text(RetroShooterSignalEncoder.encode(0xB0)), "1SS1S1SSSS")
        XCTAssertEqual(RetroShooterSignalEncoder.text(RetroShooterSignalEncoder.encode(0xB6)), "1SS1S1SS1S1S")
        XCTAssertEqual(RetroShooterSignalEncoder.text(RetroShooterSignalEncoder.encode(0xBA)), "1SS1S1S1SS1S")
    }

    func testEveryCommandLandsInTheRegister() {
        for command in RetroShooterCommand.allCases {
            let symbols = RetroShooterSignalEncoder.encode(command.rawValue)
            XCTAssertEqual(RetroShooterSignalEncoder.simulate(symbols), command.rawValue)
            // From a dirty register too: a byte shifts everything out.
            XCTAssertEqual(RetroShooterSignalEncoder.simulate(RetroShooterSignalEncoder.clean, from: 0xFF), 0)
        }
    }
}

final class RetroShooterCalibrationSessionTests: XCTestCase {
    func testFullRunSendsVendorSequence() throws {
        let link = RecordingLink()
        let session = RetroShooterCalibrationSession(link: link)
        try session.begin()
        for _ in 0..<4 { try session.recordShot() }
        XCTAssertTrue(session.isComplete)
        XCTAssertNil(session.currentTarget)
        try session.save()
        XCTAssertEqual(link.sent, ["clean", "point1", "point2", "point3", "point4", "save"])
    }

    func testTargetsMatchVendorLayout() {
        let targets = RetroShooterCalibrationSession.vendorTargets
        XCTAssertEqual(targets.map(\.name), ["center", "upper left", "lower right", "upper right"])
        XCTAssertEqual(targets.map(\.x), [0.5, 0.1, 0.9, 0.9])
        XCTAssertEqual(targets.map(\.y), [0.5, 0.1, 0.9, 0.1])
    }

    func testAbortMidRunDiscardsAndLaterShotsAreRejected() throws {
        let link = RecordingLink()
        let session = RetroShooterCalibrationSession(link: link)
        try session.begin()
        try session.recordShot()
        session.abort()
        session.abort()
        XCTAssertThrowsError(try session.recordShot())
        XCTAssertEqual(link.sent, ["clean", "point1", "abort", "clean"])
    }

    /// Regression: a shot outside a run was a silent no-op, while save()
    /// threw for the same misuse; the caller logged a shot that never
    /// reached the gun.
    func testShotBeforeBeginThrowsAndSendsNothing() {
        let link = RecordingLink()
        let session = RetroShooterCalibrationSession(link: link)
        XCTAssertThrowsError(try session.recordShot())
        XCTAssertEqual(session.shotsRecorded, 0)
        XCTAssertTrue(link.sent.isEmpty)
    }

    func testFifthShotThrowsAndSendsNothing() throws {
        let link = RecordingLink()
        let session = RetroShooterCalibrationSession(link: link)
        try session.begin()
        for _ in 0..<4 { try session.recordShot() }
        XCTAssertThrowsError(try session.recordShot())
        XCTAssertEqual(session.shotsRecorded, 4)
        XCTAssertEqual(link.sent, ["clean", "point1", "point2", "point3", "point4"])
    }

    func testShotAfterSaveThrows() throws {
        let link = RecordingLink()
        let session = RetroShooterCalibrationSession(link: link)
        try session.begin()
        for _ in 0..<4 { try session.recordShot() }
        try session.save()
        XCTAssertThrowsError(try session.recordShot())
        XCTAssertEqual(link.sent.last, "save")
    }

    func testSaveBeforeFourShotsThrowsAndSendsNothing() throws {
        let link = RecordingLink()
        let session = RetroShooterCalibrationSession(link: link)
        try session.begin()
        try session.recordShot()
        XCTAssertThrowsError(try session.save())
        XCTAssertEqual(link.sent, ["clean", "point1"])
    }

    func testFailedShotDoesNotAdvance() throws {
        let link = RecordingLink()
        let session = RetroShooterCalibrationSession(link: link)
        try session.begin()
        link.failNext = true
        XCTAssertThrowsError(try session.recordShot())
        XCTAssertEqual(session.shotsRecorded, 0)
    }

    func testAbortWithoutBeginSendsNothing() {
        let link = RecordingLink()
        RetroShooterCalibrationSession(link: link).abort()
        XCTAssertTrue(link.sent.isEmpty)
    }
}

final class OnGunCalibrationRoundTests: XCTestCase {
    func testSuccessfulSaveMarksTheGunCalibrated() {
        var round = OnGunCalibrationRound()
        XCTAssertFalse(round.savedAny)
        round.runEnded(pid: 0x5750, saved: true)
        XCTAssertTrue(round.isCompleted(0x5750))
        XCTAssertFalse(round.isCompleted(0x5751))
        XCTAssertTrue(round.savedAny)
    }

    /// Regression: a gun whose save() threw was still marked completed,
    /// so it showed "calibrated" and the helper reported saved=1.
    func testFailedSaveNeitherCompletesTheGunNorCountsAsSaved() {
        var round = OnGunCalibrationRound()
        round.runEnded(pid: 0x5750, saved: false)
        XCTAssertFalse(round.isCompleted(0x5750))
        XCTAssertTrue(round.completedPIDs.isEmpty)
        XCTAssertFalse(round.savedAny)
    }

    func testFailedGunDoesNotHideAnotherGunsSave() {
        var round = OnGunCalibrationRound()
        round.runEnded(pid: 0x5750, saved: false)
        round.runEnded(pid: 0x5751, saved: true)
        XCTAssertEqual(round.completedPIDs, [0x5751])
        XCTAssertTrue(round.savedAny)
    }

    func testRetryAfterFailedSaveCompletesTheGun() {
        var round = OnGunCalibrationRound()
        round.runEnded(pid: 0x5750, saved: false)
        round.runEnded(pid: 0x5750, saved: true)
        XCTAssertTrue(round.isCompleted(0x5750))
    }
}

final class OnGunCalibrationRegistryTests: XCTestCase {
    private struct OtherBackend: OnGunCalibrationBackend {
        let name = "Other"
        let targets = [OnGunCalibrationTarget(name: "middle", x: 0.5, y: 0.5)]
        func supports(vendorID: Int, productID: Int) -> Bool { vendorID == 0x1234 }
        func makeSession(vendorID: Int, productID: Int) throws -> OnGunCalibrationSession {
            throw OnGunCalibrationError("unused")
        }
    }

    func testRetroShooterOnlyClaimsRetroShooterGuns() {
        let registry = OnGunCalibrationRegistry(backends: [RetroShooterCalibrationBackend { _ in RecordingLink() }])
        XCTAssertEqual(registry.backend(vendorID: 0x0483, productID: 0x5750)?.name, "RetroShooter")
        XCTAssertEqual(registry.backend(vendorID: 0x0483, productID: 0x5751)?.name, "RetroShooter")
        XCTAssertNil(registry.backend(vendorID: 0x0483, productID: 0x6011)) // OmniEmu virtual stick
        XCTAssertNil(registry.backend(vendorID: 0x16C0, productID: 0x0F38)) // Sinden
    }

    func testNewFamiliesPlugInWithoutChangingExistingOnes() {
        let registry = OnGunCalibrationRegistry(backends: [RetroShooterCalibrationBackend { _ in RecordingLink() }, OtherBackend()])
        XCTAssertEqual(registry.backend(vendorID: 0x1234, productID: 1)?.name, "Other")
        XCTAssertEqual(registry.backend(vendorID: 0x0483, productID: 0x5750)?.name, "RetroShooter")
    }

    func testBackendRefusesForeignGun() {
        let backend = RetroShooterCalibrationBackend { _ in RecordingLink() }
        XCTAssertThrowsError(try backend.makeSession(vendorID: 0x16C0, productID: 0x0F38))
    }
}

private final class RecordingTransport: RetroShooterUSBTransport {
    let manufacturerStringIndex: UInt8 = 1
    let productStringIndex: UInt8 = 2
    let serialStringIndex: UInt8 = 3
    var requests: [(index: UInt8, language: UInt16)] = []

    func getDescriptor(type: UInt8, index: UInt8, languageID: UInt16, length: UInt16) throws -> [UInt8] {
        requests.append((index, languageID))
        return []
    }
}

final class RetroShooterLinkTests: XCTestCase {
    func testSymbolsBecomeStringReadsThatBypassTheMacCache() throws {
        let transport = RecordingTransport()
        let link = RetroShooterLinkImpl(transport: transport, sleep: { _ in })
        try link.send(.point1) // 1SS1S1SSSS
        XCTAssertEqual(transport.requests.map(\.index), [2, 1, 1, 2, 1, 2, 1, 1, 1, 1])
        // 0x0409 is the gun's own language: macOS would answer from its cache.
        XCTAssertTrue(transport.requests.allSatisfy { $0.language != 0x0409 })
    }
}
