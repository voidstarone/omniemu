import SwiftUI

/// What comes before the games on a console's shelf: the core to install and
/// a place for the BIOS while they are missing, and a place for games while
/// there are none.
struct HomeSetupCards: View {
    let model: HomeModel
    let shelf: HomeShelf

    /// As high as the covers, but never too low for the text.
    private var height: CGFloat { HomeShelfView.coverHeight * max(1, model.tileScale) }

    var body: some View {
        if let console = shelf.console {
            ForEach(model.setupPrompts.steps(for: shelf), id: \.title) { step in
                HomeSetupStepCard(
                    step: step,
                    height: height,
                    perform: { model.setupPrompts.perform($0, for: console) },
                    addFiles: { model.setupPrompts.addBIOS($0, for: console) }
                )
            }
            if shelf.games.isEmpty {
                HomeGamesWell(prompts: model.setupPrompts, console: console, height: height) { model.actions?.importGames($0) ?? false }
            }
        }
    }
}

private struct HomeSetupStepCard: View {
    let step: PlatformPlayerGuide.Step
    let height: CGFloat
    let perform: (PlatformPlayerGuide.Action) -> Void
    let addFiles: ([URL]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if step.isBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: step.well == nil ? "arrow.down.circle" : "square.and.arrow.down")
                        .foregroundStyle(Color.accentColor)
                }
                Text(step.well?.title ?? step.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            }
            Text(step.well?.text ?? step.text)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(5)
                .help(step.text)
            if let link = step.well?.link { Text(link).font(.system(size: 11)).lineLimit(1) }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                ForEach(step.buttons, id: \.title) { button in
                    Button(button.title) { perform(button.action) }.disabled(!button.isEnabled)
                }
            }
        }
        .padding(14)
        .frame(width: 310, height: height, alignment: .topLeading)
        .background {
            if step.well != nil {
                FileDropArea { files in
                    addFiles(files)
                    return true
                }
            }
        }
        .background(HomeColors.stepCard, in: RoundedRectangle(cornerRadius: HomeCardOutline.cornerRadius, style: .continuous))
        .overlay { if step.well != nil { HomeCardOutline() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(step.title)
    }
}

/// Stands for the games of a console that has none.
private struct HomeGamesWell: View {
    let prompts: ConsoleSetupPrompts
    let console: ConsoleCatalog.Console
    let height: CGFloat
    let onDrop: ([URL]) -> Bool

    @State private var icon: NSImage?

    var body: some View {
        VStack(spacing: 10) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().scaledToFit()
                } else {
                    Image(systemName: "gamecontroller").font(.system(size: 40)).foregroundStyle(.tertiary)
                }
            }
            .frame(width: 84, height: 84)
            .accessibilityHidden(true)
            Text(String(localized: "Drag & Drop \(console.title) Games Here"))
                .font(.system(size: 13, weight: .semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .padding(14)
        .frame(width: 250, height: height)
        .background { FileDropArea(onDrop: onDrop) }
        .overlay { HomeCardOutline() }
        .task(id: console.key) { icon = await prompts.icon(for: console) }
    }
}

/// The dashes round a place to drop files on.
private struct HomeCardOutline: View {
    static let cornerRadius: CGFloat = 12

    var body: some View {
        RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
            .strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .allowsHitTesting(false)
    }
}

/// Takes files from the Finder in its own area only. SwiftUI's drop
/// destinations would have the whole view turn away what is dropped beside
/// them, which the library window takes.
private struct FileDropArea: NSViewRepresentable {
    let onDrop: ([URL]) -> Bool

    func makeNSView(context: Context) -> FileDropView {
        let view = FileDropView()
        view.cornerRadius = HomeCardOutline.cornerRadius
        view.canAccept = { !$0.isEmpty }
        return view
    }

    func updateNSView(_ view: FileDropView, context: Context) {
        view.onDrop = { $0.isEmpty ? false : onDrop($0) }
    }
}
