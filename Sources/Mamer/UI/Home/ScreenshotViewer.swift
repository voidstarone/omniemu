import SwiftUI

/// One screenshot as large as it goes over the page, with ways to the others.
struct ScreenshotViewer: View {
    let model: HomeModel
    let screens: [NSImage]
    let index: Int
    let size: CGSize

    var body: some View {
        ZStack {
            Color.black.opacity(0.82)
                .contentShape(Rectangle())
                .onTapGesture { model.closeScreen() }
            Image(nsImage: screens[index])
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .black.opacity(0.6), radius: 24, y: 10)
                .frame(maxWidth: max(size.width - 150, 100), maxHeight: max(size.height - 100, 100))
                .onTapGesture { model.closeScreen() }
                .accessibilityLabel(String(localized: "Screenshot"))
                .id(index)
                .transition(.opacity)
            if screens.count > 1 {
                HStack {
                    button("chevron.left", String(localized: "Previous Screenshot")) { model.stepScreen(by: -1) }
                        .disabled(index == 0)
                    Spacer()
                    button("chevron.right", String(localized: "Next Screenshot")) { model.stepScreen(by: 1) }
                        .disabled(index == screens.count - 1)
                }
                .padding(.horizontal, 18)
                Text(verbatim: "\(index + 1) / \(screens.count)")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 16)
            }
            button("xmark", String(localized: "Close")) { model.closeScreen() }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(18)
        }
        .frame(width: size.width, height: size.height)
        .accessibilityAddTraits(.isModal)
    }

    private func button(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
        }
        .buttonStyle(RoundButtonStyle())
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct RoundButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .frame(width: 38, height: 38)
            .background(.white.opacity(configuration.isPressed ? 0.32 : 0.16), in: Circle())
            .contentShape(Circle())
            .opacity(isEnabled ? 1 : 0.25)
    }
}
