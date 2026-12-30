import AppKit
import SwiftUI
import XCTest
@testable import OmniEmu

@MainActor
final class GameMediaTests: XCTestCase {
    /// Keeps the slots in memory.
    private final class Editor: GameMediaEditing {
        var media = ChosenMedia()
        var box: [MediaSlot: Data] = [:]
        var options: [ArtworkOption] = []

        func chosenMedia(for game: GameDefinition) async -> ChosenMedia { media }
        func automaticBox(for game: GameDefinition) async -> [MediaSlot: Data] { box }
        func availableMedia(for game: GameDefinition) -> AsyncStream<ArtworkOption> {
            AsyncStream { continuation in
                options.forEach { continuation.yield($0) }
                continuation.finish()
            }
        }
        func setMedia(_ pictures: [Data], in slot: MediaSlot, for game: GameDefinition) async throws {
            media.leftEmpty.remove(slot)
            media.pictures[slot] = pictures
        }
        func suggestedSplit(of picture: Data, in slot: MediaSlot, for game: GameDefinition) async -> CGFloat? {
            slot.spineSide == nil ? nil : 0.9
        }
        func split(_ picture: Data, at line: CGFloat, in slot: MediaSlot, for game: GameDefinition) async throws {
            guard let side = slot.spineSide, let split = BoxSplit(cutting: picture, at: line, usualSide: side) else {
                throw GameMediaError.cannotSplit
            }
            media.pictures[slot] = [split.face]
            media.pictures[.boxSpine] = [split.spine]
        }
        func leaveEmpty(_ slot: MediaSlot, for game: GameDefinition) async throws {
            media.pictures[slot] = nil
            media.leftEmpty.insert(slot)
        }
        func useAutomatic(_ slot: MediaSlot, for game: GameDefinition) async throws {
            media.pictures[slot] = nil
            media.leftEmpty.remove(slot)
        }
    }

    private let game = GameDefinition.fixture(shortName: "genesis/Sonic", title: "Sonic", consoleKey: "genesis")
    private var identity: GameIdentity { GameIdentity(of: game) }

    private func png(_ width: Int, _ height: Int, _ color: NSColor = .red) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage().flatMap(ImageShrinker.png))
    }

    private func store(_ fs: FakeFS) -> GameMediaStore {
        GameMediaStore(
            covers: ArtworkFileStore(directory: AppPaths.fixture.customArtworkDirectory, fs: fs),
            directory: AppPaths.fixture.mediaDirectory, fs: fs
        )
    }

    // MARK: - Storage

    func testSlotsKeepTheirPicturesInOrder() throws {
        let store = store(FakeFS())
        let (a, b, c) = try (png(10, 10), png(11, 10), png(12, 10))
        try store.set([a, b, c], in: .screenshots, of: identity)
        try store.set([b], in: .boxBack, of: identity)
        XCTAssertEqual(store.pictures(in: .screenshots, of: identity), [a, b, c])
        XCTAssertEqual(store.pictures(in: .boxBack, of: identity), [b])
        XCTAssertEqual(store.pictures(in: .boxFront, of: identity), [])

        try store.set([c], in: .screenshots, of: identity)
        XCTAssertEqual(store.pictures(in: .screenshots, of: identity), [c], "the others are gone")
        try store.set([], in: .screenshots, of: identity)
        XCTAssertEqual(store.pictures(in: .screenshots, of: identity), [])
        XCTAssertThrowsError(try store.set([Data("no".utf8)], in: .flyer, of: identity))
    }

    func testPicturesFollowAGameToAnotherEmulator() throws {
        let store = store(FakeFS())
        let (a, b) = try (png(10, 10), png(11, 10))
        try store.set([a, b], in: .screenshots, of: identity)
        try store.set([a], in: .boxFront, of: identity)
        let move = GameDataMove(from: identity, to: GameIdentity(emulatorID: "other", shortName: "Sonic"))
        XCTAssertTrue(store.carry(move))
        XCTAssertEqual(store.pictures(in: .screenshots, of: move.to), [a, b])
        XCTAssertEqual(store.pictures(in: .boxFront, of: move.to), [a])
        XCTAssertEqual(store.pictures(in: .screenshots, of: move.from), [])
        XCTAssertFalse(store.carry(move))
    }

    // MARK: - Wraparound

    func testAWraparoundIsCutIntoBackSpineAndFront() throws {
        let sides = try XCTUnwrap(BoxWrap.sides(of: CGSize(width: 1500, height: 1000), spineDepth: 0.1))
        XCTAssertEqual(sides.back, CGRect(x: 0, y: 0, width: 700, height: 1000))
        XCTAssertEqual(sides.spine, CGRect(x: 700, y: 0, width: 100, height: 1000))
        XCTAssertEqual(sides.front, CGRect(x: 800, y: 0, width: 700, height: 1000))
        XCTAssertNil(BoxWrap.sides(of: CGSize(width: 700, height: 1000), spineDepth: 0.1), "only a front")

        let wrap = try XCTUnwrap(BoxWrap(cutting: png(150, 100), spineDepth: 0.1))
        XCTAssertEqual(NSBitmapImageRep(data: wrap.front)?.pixelsWide, 70)
        XCTAssertEqual(NSBitmapImageRep(data: wrap.spine)?.pixelsWide, 10)
        XCTAssertEqual(try BoxWrap(cutting: png(150, 100), spineDepth: 0.1), wrap, "the same sides every time")
    }

    // MARK: - Splitting

    func testTheNarrowPartIsTheSpineOnEitherSide() throws {
        let size = CGSize(width: 1000, height: 1200)
        let back = try XCTUnwrap(BoxSplit.parts(of: size, line: 0.9, usualSide: .right))
        XCTAssertEqual(back.face, CGRect(x: 0, y: 0, width: 900, height: 1200))
        XCTAssertEqual(back.spine, CGRect(x: 900, y: 0, width: 100, height: 1200))
        let front = try XCTUnwrap(BoxSplit.parts(of: size, line: 0.1, usualSide: .right))
        XCTAssertEqual(front.spine, CGRect(x: 0, y: 0, width: 100, height: 1200))
        XCTAssertEqual(front.face, CGRect(x: 100, y: 0, width: 900, height: 1200))
        XCTAssertEqual(BoxSplit.parts(of: size, line: 0.5, usualSide: .left)?.spine.minX, 0)
        XCTAssertNil(BoxSplit.parts(of: size, line: 0, usualSide: .left))
        XCTAssertNil(BoxSplit.parts(of: size, line: 1, usualSide: .left))
    }

    func testTheLineStartsWhereASpineUsuallyEnds() throws {
        let picture = try png(100, 100)
        XCTAssertEqual(try XCTUnwrap(BoxSplit.suggestedLine(for: picture, usualSide: .left, spineDepth: 0.1)), 0.1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(BoxSplit.suggestedLine(for: picture, usualSide: .right, spineDepth: 0.1)), 0.9, accuracy: 0.001)
    }

    func testSplittingABackFillsTheBackAndTheSpine() async throws {
        let editor = Editor()
        editor.box = try [.boxBack: png(100, 100), .boxSpine: png(9, 100)]
        let model = GameMediaModel(game: game, editor: editor, files: FakeFS())
        await model.load()
        let spine = try XCTUnwrap(model.items(in: .boxSpine).first)
        let none = await model.splitDraft(of: spine, in: .boxSpine)
        XCTAssertNil(none)
        let back = try XCTUnwrap(model.items(in: .boxBack).first)
        let found = await model.splitDraft(of: back, in: .boxBack)
        let draft = try XCTUnwrap(found)
        await model.split(draft, at: 0.8)
        XCTAssertNil(model.errorMessage)
        func width(_ slot: MediaSlot) -> Int? { model.items(in: slot).first.flatMap { NSBitmapImageRep(data: $0.data)?.pixelsWide } }
        XCTAssertEqual(width(.boxBack), 80)
        XCTAssertEqual(width(.boxSpine), 20)
        XCTAssertEqual(model.source(of: .boxSpine), .chosen)
    }

    // MARK: - Editor

    func testSlotsFillThemselvesUntilTheUserChooses() async throws {
        let editor = Editor()
        let (front, snap, second, title) = try (png(7, 10), png(20, 10), png(21, 10), png(22, 10))
        editor.box = [.boxFront: front]
        editor.options = [
            ArtworkOption(sourceName: "x", kind: .snap, data: snap),
            ArtworkOption(sourceName: "x", kind: .title, data: title),
            ArtworkOption(sourceName: "x", kind: .snap, data: second),
        ]
        let model = GameMediaModel(game: game, editor: editor, files: FakeFS())
        await model.load()
        XCTAssertEqual(model.items(in: .boxFront).map(\.data), [front])
        XCTAssertEqual(model.items(in: .screenshots).map(\.data), [snap, second])
        XCTAssertEqual(model.items(in: .titleScreen).map(\.data), [title])
        XCTAssertEqual(model.source(of: .screenshots), .automatic)

        // Dropping adds to the screenshots and replaces elsewhere.
        let titleItem = try XCTUnwrap(model.available.first { $0.data == title })
        await model.drop([.item(titleItem.id)], on: .screenshots)
        XCTAssertEqual(editor.media.pictures[.screenshots], [snap, second, title])
        await model.drop([.item(titleItem.id)], on: .boxFront)
        XCTAssertEqual(model.items(in: .boxFront).map(\.data), [title])
        XCTAssertEqual(model.source(of: .boxFront), .chosen)

        await model.remove(try XCTUnwrap(model.items(in: .screenshots).first), from: .screenshots)
        XCTAssertEqual(editor.media.pictures[.screenshots], [second, title])
        await model.remove(try XCTUnwrap(model.items(in: .titleScreen).first), from: .titleScreen)
        XCTAssertEqual(model.source(of: .titleScreen), .leftEmpty)
        await model.useAutomatic(.titleScreen)
        XCTAssertEqual(model.items(in: .titleScreen).map(\.data), [title])
        await model.useAutomatic(.boxFront)
        XCTAssertEqual(model.items(in: .boxFront).map(\.data), [front])
    }

    func testFilesFromTheFinderAreTakenWhenTheyArePictures() async throws {
        let fs = FakeFS()
        let picture = try png(10, 10)
        let (good, bad) = (URL(fileURLWithPath: "/pictures/a.png"), URL(fileURLWithPath: "/pictures/a.txt"))
        try fs.createDirectory(at: good.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fs.writeData(picture, to: good, options: [])
        try fs.writeData(Data("text".utf8), to: bad, options: [])
        let editor = Editor()
        let model = GameMediaModel(game: game, editor: editor, files: fs)
        await model.drop([.file(bad)], on: .flyer)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertNil(editor.media.pictures[.flyer])
        await model.drop([.file(good)], on: .flyer)
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(editor.media.pictures[.flyer], [picture])
    }

    func testAChosenBackgroundBeatsTheKeptOneAndNoneShowsNone() async throws {
        let finder = try FakePictureFinder([ArtworkOption(sourceName: "x", kind: .snap, data: png(20, 10))])
        let pictures = GamePictureLibrary(finder: finder, paths: .fixture, fs: FakeFS())
        _ = await pictures.backdrop(for: game)
        finder.choice = try .picture(png(30, 10))
        let chosen = await pictures.backdrop(for: game)
        XCTAssertEqual(chosen?.size.width, 30)
        finder.choice = .nothing
        let none = await pictures.backdrop(for: game)
        XCTAssertNil(none)
    }

    func testEveryKindOfImageHasASlot() {
        XCTAssertEqual(MediaSlot.usual(for: .boxBack), .boxBack)
        XCTAssertEqual(MediaSlot.usual(for: .snap), .screenshots)
        XCTAssertEqual(MediaSlot.usual(for: .poster), .boxFront)
    }

    // MARK: - LOOK
}
