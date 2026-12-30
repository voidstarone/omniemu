import SwiftUI

/// Get Info's media editor: a game's slots on top, and below them every
/// picture the sources have, to drag there.
struct GameMediaView: View {
    let model: GameMediaModel
    let height: CGFloat
    let onDone: () -> Void

    /// The usual height, or less on a small screen: the sheet hangs below
    /// a title bar. The slots keep their size and the tray gives way.
    static func height(onScreenOf screenHeight: CGFloat?) -> CGFloat {
        min(700, max(480, (screenHeight ?? .infinity) - 60))
    }

    @State private var splitting: GameMediaModel.SplitDraft?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(String(localized: "Media for \(model.game.displayTitle)")).font(.headline).lineLimit(1)
            slots
            Divider()
            tray
            footer
        }
        .padding(16)
        .frame(width: 860, height: height)
        .task { await model.load() }
        .sheet(item: $splitting) { draft in
            BoxSplitView(draft: draft, onCancel: { splitting = nil }) { line in
                splitting = nil
                Task { await model.split(draft, at: line) }
            }
        }
    }

    private var slots: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 12) {
            GridRow {
                ForEach([MediaSlot.boxFront, .boxBack, .boxSpine, .boxWrap]) { slotView($0) }
            }
            GridRow {
                ForEach([MediaSlot.titleScreen, .flyer, .background, .screenshots]) { slotView($0) }
            }
        }
    }

    private func slotView(_ slot: MediaSlot) -> some View {
        MediaSlotView(model: model, slot: slot) { item in
            Task { splitting = await model.splitDraft(of: item, in: slot) }
        }
    }

    private var tray: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 12, alignment: .top)], spacing: 14) {
                ForEach(model.available) { item in
                    AvailableMediaTile(model: model, item: item)
                }
            }
            .padding(4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack {
            if model.isSearching { ProgressView().controlSize(.small) }
            Text(status).font(.caption).foregroundStyle(model.errorMessage == nil ? Color.secondary : .red)
            Spacer()
            Button(String(localized: "Done"), action: onDone).keyboardShortcut(.defaultAction)
        }
    }

    private var status: String {
        if let message = model.errorMessage { return message }
        if model.isSearching { return String(localized: "Searching the sources… \(model.available.count) found") }
        return model.available.isEmpty
            ? String(localized: "No source has an image for this game. Drag pictures here from the Finder.")
            : String(localized: "Drag pictures onto the slots, from here or from the Finder.")
    }
}

/// One slot, with what is in it.
private struct MediaSlotView: View {
    let model: GameMediaModel
    let slot: MediaSlot
    /// Asks where the spine is in a picture that shows it too.
    let onSplit: (GameMediaModel.Item) -> Void

    @State private var isTargeted = false
    @State private var isChoosingFile = false

    private var source: GameMediaModel.Source { model.source(of: slot) }

    var body: some View {
        let items = model.items(in: slot)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(slot.label).font(.caption.weight(.medium)).lineLimit(1)
                Spacer(minLength: 0)
                menu
            }
            content(items)
                .frame(maxWidth: .infinity)
                .frame(height: 130)
                .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(isTargeted ? Color.accentColor : .secondary.opacity(0.35), lineWidth: isTargeted ? 3 : 1)
                )
                .contentShape(Rectangle())
                .dropDestination(for: MediaDrag.self) { drags, _ in
                    Task { await model.drop(drags, on: slot) }
                    return true
                } isTargeted: { isTargeted = $0 }
            Text(caption(isEmpty: items.isEmpty)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.image], allowsMultipleSelection: slot.holdsSeveral) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            Task { await model.drop(urls.map(MediaDrag.file), on: slot) }
        }
    }

    @ViewBuilder private func content(_ items: [GameMediaModel.Item]) -> some View {
        if slot.holdsSeveral, !items.isEmpty {
            ScrollView(.horizontal) {
                HStack(spacing: 6) { ForEach(items) { picture($0).frame(maxWidth: 170) } }.padding(6)
            }
        } else if let item = items.first {
            picture(item).padding(6)
        } else {
            Image(systemName: source == .leftEmpty ? "nosign" : "photo").font(.title2).foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder private func picture(_ item: GameMediaModel.Item) -> some View {
        if slot.spineSide == nil {
            plainPicture(item) { removeButton(item) }
        } else {
            plainPicture(item) {
                Button(String(localized: "Split Off Spine…")) { onSplit(item) }
                removeButton(item)
            }
            .onTapGesture(count: 2) { onSplit(item) }
            .help(String(localized: "Double-click to split off the spine"))
            .accessibilityAction(named: String(localized: "Split Off Spine…")) { onSplit(item) }
        }
    }

    private func removeButton(_ item: GameMediaModel.Item) -> some View {
        Button(String(localized: "Remove")) { Task { await model.remove(item, from: slot) } }
    }

    private func plainPicture(_ item: GameMediaModel.Item, @ViewBuilder menu: () -> some View) -> some View {
        Image(nsImage: item.thumbnail)
            .resizable()
            .scaledToFit()
            .opacity(source == .automatic ? 0.75 : 1)
            .draggable(MediaDrag.item(item.id))
            .contextMenu(menuItems: menu)
            .accessibilityLabel(item.option?.caption ?? slot.label)
    }

    private var menu: some View {
        Menu {
            Button(String(localized: "Choose File…")) { isChoosingFile = true }
            Divider()
            Button(slot == .boxWrap ? String(localized: "Remove") : String(localized: "Fill Automatically")) {
                Task { await model.useAutomatic(slot) }
            }
            .disabled(source == .automatic)
            if slot.canBeLeftEmpty {
                Button(String(localized: "Leave Empty")) { Task { await model.leaveEmpty(slot) } }
                    .disabled(source == .leftEmpty)
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(slot.label)
    }

    private func caption(isEmpty: Bool) -> String {
        switch source {
        case .chosen: String(localized: "Chosen by you")
        case .leftEmpty: String(localized: "Left empty")
        case .automatic where slot == .boxWrap: String(localized: "Fills the front, back and spine")
        case .automatic: isEmpty ? String(localized: "Nothing found") : String(localized: "Automatic")
        }
    }
}

/// A picture a source has. Dragging is one way to use it, its menu another.
private struct AvailableMediaTile: View {
    let model: GameMediaModel
    let item: GameMediaModel.Item

    private var usual: MediaSlot { item.option.map { .usual(for: $0.kind) } ?? .boxFront }

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: item.thumbnail).resizable().scaledToFit().frame(height: 100)
            Text(item.option?.caption ?? "").font(.caption2).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).lineLimit(3)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .draggable(MediaDrag.item(item.id))
        .onTapGesture(count: 2) { use(in: usual) }
        .contextMenu { slotButtons }
        .help(String(localized: "Double-click to use as: \(usual.label)"))
        .accessibilityElement(children: .combine)
        .accessibilityActions { slotButtons }
    }

    private var slotButtons: some View {
        ForEach(MediaSlot.allCases) { slot in
            Button(String(localized: "Use as: \(slot.label)")) { use(in: slot) }
        }
    }

    private func use(in slot: MediaSlot) {
        Task { await model.drop([.item(item.id)], on: slot) }
    }
}
