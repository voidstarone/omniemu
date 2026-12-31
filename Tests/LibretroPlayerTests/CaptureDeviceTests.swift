import Clocks
import AVFoundation
@testable import LibretroPlayerLib
import os
import PlayerControl
import XCTest

final class CaptureDeviceTests: XCTestCase {
    private static let desk = ConnectedCaptureDevice(id: "usb:1", name: "Desk"), mac = ConnectedCaptureDevice(id: "mac", name: "Mac")

    private struct Desk: CaptureDeviceFinding {
        func devices(_ kind: CaptureKind) -> [ConnectedCaptureDevice] { kind == .camera ? [mac, desk] : [] }
        func usualDevice(_ kind: CaptureKind) -> ConnectedCaptureDevice? { kind == .camera ? mac : nil }
    }

    /// Answers when the test says so.
    private final class User: CaptureAuthorizing {
        private struct State {
            var status = AVAuthorizationStatus.notDetermined
            var answers: [@Sendable (Bool) -> Void] = []
        }

        private let state = OSAllocatedUnfairLock(uncheckedState: State())
        init(_ status: AVAuthorizationStatus) { state.withLock { $0.status = status } }
        var questions: Int { state.withLock { $0.answers.count } }
        func status(_ kind: CaptureKind) -> AVAuthorizationStatus { kind == .camera ? state.withLock { $0.status } : .authorized }
        func requestAccess(_ kind: CaptureKind, answer: @escaping @Sendable (Bool) -> Void) { state.withLock { $0.answers.append(answer) } }

        func answer(_ isAllowed: Bool) {
            state.withLock { state in
                state.status = isAllowed ? .authorized : .denied
                return state.answers
            }.forEach { $0(isAllowed) }
        }
    }

    /// What was switched on and off, and the way to send something.
    private final class Log<Sent>: Sendable {
        private struct State {
            var calls: [String] = []
            var send: (@Sendable (Sent) -> Void)?
        }

        private let state = OSAllocatedUnfairLock(uncheckedState: State())
        var calls: [String] { state.withLock { $0.calls } }
        func send(_ sent: Sent) { state.withLockUnchecked { $0.send }?(sent) }

        func session(_ device: ConnectedCaptureDevice, _ send: @escaping @Sendable (Sent) -> Void) -> CaptureSession {
            state.withLock {
                $0.calls.append(device.name)
                $0.send = send
            }
            return Session { [state] in state.withLock { $0.calls.append("stop") } }
        }
    }

    private final class Session: CaptureSession {
        private let onStop: () -> Void
        init(onStop: @escaping () -> Void) { self.onStop = onStop }
        func stop() { onStop() }
    }

    func testEachKindIsListedAndRefusedByItself() {
        let lister = CaptureDeviceListerImpl(finder: Desk(), authorizer: User(.denied))
        XCTAssertTrue(lister.isRefused(.camera))
        XCTAssertFalse(lister.isRefused(.microphone))
        XCTAssertEqual(lister.devices(.camera), [Self.mac, Self.desk])
        XCTAssertEqual(lister.devices(.microphone), [])
    }

    func testTheUsualDeviceStandsInForOneThatIsAway() {
        XCTAssertEqual(CaptureSource.automatic.device(.camera, among: Desk()), Self.mac)
        XCTAssertEqual(CaptureSource.device(id: "usb:1").device(.camera, among: Desk()), Self.desk)
        XCTAssertEqual(CaptureSource.device(id: "usb:9").device(.camera, among: Desk()), Self.mac)
        XCTAssertNil(CaptureSource.device(id: "usb:1").device(.microphone, among: Desk()))
    }

    func testTheCameraWaitsForTheUserAndTheGame() throws {
        let user = User(.notDetermined), log = Log<CameraPicture>()
        let camera = CameraInput(source: .device(id: "usb:1"), finder: Desk(), authorizer: user) { device, _, send in log.session(device, send) }
        let picture = try XCTUnwrap(CameraPicture(width: 1, height: 1, pixels: [7]))
        func settle() { camera.queue.sync {} }
        camera.start()
        settle()
        XCTAssertEqual(user.questions, 1)
        XCTAssertEqual(log.calls, [])
        camera.stop()
        settle()
        user.answer(true)
        settle()
        XCTAssertEqual(log.calls, [], "the game does not look any more")

        camera.start()
        settle()
        XCTAssertEqual(log.calls, ["Desk"])
        log.send(picture)
        XCTAssertEqual(camera.takePicture(), picture)
        XCTAssertNil(camera.takePicture(), "once")
        camera.stop()
        log.send(picture)
        settle()
        XCTAssertEqual(log.calls, ["Desk", "stop"])
        camera.start()
        XCTAssertNil(camera.takePicture(), "an old one")
    }

    func testARefusedCameraStaysOff() {
        let log = Log<CameraPicture>()
        let camera = CameraInput(source: .automatic, finder: Desk(), authorizer: User(.denied)) { device, _, send in log.session(device, send) }
        camera.start()
        camera.queue.sync {}
        XCTAssertEqual(log.calls, [])
    }

    func testTheMicrophoneStopsWhenTheGameDoesNotListen() {
        struct OneMicrophone: CaptureDeviceFinding {
            func devices(_ kind: CaptureKind) -> [ConnectedCaptureDevice] { [] }
            func usualDevice(_ kind: CaptureKind) -> ConnectedCaptureDevice? { CaptureDeviceTests.mac }
        }
        let time = OSAllocatedUnfairLock(initialState: 100.0), log = Log<[Int16]>()
        let microphone = MicrophoneInput(
            source: .automatic, finder: OneMicrophone(), authorizer: User(.authorized), clock: StubUptimeClock { time.withLock { $0 } }
        ) { device, _, _, send in log.session(device, send) }
        func read() -> [Int16] {
            var samples = [Int16](repeating: 0, count: 8)
            let count = samples.withUnsafeMutableBufferPointer { microphone.read(into: $0) }
            microphone.queue.sync {}
            return Array(samples.prefix(count))
        }
        XCTAssertEqual(read(), [])
        XCTAssertEqual(log.calls, ["Mac"])
        microphone.queue.sync { log.send([1, 2]) }
        XCTAssertEqual(read(), [1, 2])
        time.withLock { $0 += 3 }
        microphone.queue.sync { log.send([3]) }
        XCTAssertEqual(log.calls, ["Mac", "stop"])
    }

    func testACameraIsAskedForItsOwnShape() {
        XCTAssertTrue(CameraPicture.sizeToAskFor(cameraWidth: 1920, height: 1080) == (852, 480))
        XCTAssertTrue(CameraPicture.sizeToAskFor(cameraWidth: 320, height: 240) == (320, 240))
        XCTAssertTrue(CameraPicture.sizeToAskFor(cameraWidth: 0, height: 0) == (0, 0))
    }
}
