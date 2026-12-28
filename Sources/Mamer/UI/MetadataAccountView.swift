import AppKit

/// The sign-in form for the selected metadata source: its fields, Sign In
/// and Sign Out, and where to get the values. Empty and hidden for sources
/// that need no account. Signing in takes effect at once; it is not part
/// of the Preferences draft, the way a system account is not.
@MainActor
final class MetadataAccountView: NSView, NSTextFieldDelegate {
    /// Runs after a sign-in or sign-out, so the source list can refresh.
    var onChange: (() -> Void)?

    private let accounts: MetadataAccounts
    private let links: LinkOpening
    private var descriptor: AgentDescriptor?
    private var fields: [String: NSTextField] = [:]

    private let stack = NSStackView()
    private let titleLabel = PrefsLayout.sectionLabel(String(localized: "Account"))
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let instructionsLabel = NSTextField(wrappingLabelWithString: "")
    private let formStack = NSStackView()
    private let signUpButton = NSButton()
    private let signInButton = NSButton()
    private let signOutButton = NSButton()
    private let progress = NSProgressIndicator()
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private var signInTask: Task<Void, Never>?

    init(accounts: MetadataAccounts, links: LinkOpening) {
        self.links = links
        self.accounts = accounts
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        build()
        isHidden = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    private func build() {
        for label in [statusLabel, instructionsLabel, messageLabel] {
            label.font = .systemFont(ofSize: 11)
            label.translatesAutoresizingMaskIntoConstraints = false
        }
        instructionsLabel.textColor = .secondaryLabelColor
        messageLabel.textColor = .secondaryLabelColor

        formStack.orientation = .vertical
        formStack.alignment = .leading
        formStack.spacing = 6
        formStack.translatesAutoresizingMaskIntoConstraints = false

        PrefsLayout.configureButton(signUpButton, title: String(localized: "Get Credentials…"), target: self, action: #selector(openSignUp(_:)))
        PrefsLayout.configureButton(signInButton, title: String(localized: "Sign In"), target: self, action: #selector(signIn(_:)))
        PrefsLayout.configureButton(signOutButton, title: String(localized: "Sign Out"), target: self, action: #selector(signOut(_:)))
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        progress.translatesAutoresizingMaskIntoConstraints = false

        let buttons = NSStackView(views: [signInButton, signOutButton, signUpButton, progress])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [titleLabel, statusLabel, instructionsLabel, formStack] as [NSView] {
            PrefsLayout.addFullWidth(view, to: stack)
        }
        stack.addArrangedSubview(buttons)
        PrefsLayout.addFullWidth(messageLabel, to: stack)

        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    /// Shows the form for `descriptor`, or hides the panel when the source
    /// needs no account (or nothing is selected).
    func show(_ descriptor: AgentDescriptor?) {
        guard descriptor?.id != self.descriptor?.id || descriptor == nil else { return }
        signInTask?.cancel()
        signInTask = nil
        progress.stopAnimation(nil)
        self.descriptor = descriptor
        messageLabel.stringValue = ""
        rebuildForm()
        refresh()
    }

    private func rebuildForm() {
        fields = [:]
        for view in formStack.arrangedSubviews {
            formStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        guard let descriptor, let account = descriptor.account else {
            isHidden = true
            return
        }
        isHidden = false
        titleLabel.stringValue = String(localized: "\(descriptor.displayName) account (Twitch developer app)")
        instructionsLabel.stringValue = account.instructions
        signUpButton.isHidden = account.signUpURL == nil
        let saved = accounts.visibleCredentials(agentID: descriptor.id)
        for field in account.fields {
            let input: NSTextField = field.isSecret ? NSSecureTextField() : NSTextField()
            PrefsLayout.configureField(input, placeholder: field.label, delegate: self)
            input.stringValue = saved[field.id] ?? ""
            input.widthAnchor.constraint(equalToConstant: 360).isActive = true
            fields[field.id] = input
            formStack.addArrangedSubview(PrefsLayout.labeledRow(field.label, controls: [input], labelWidth: 100))
        }
    }

    private func refresh() {
        guard let descriptor, let account = descriptor.account else { return }
        let signedIn = accounts.isSignedIn(agentID: descriptor.id)
        let busy = signInTask != nil
        statusLabel.stringValue = MetadataAccountPresentation.status(signedIn: signedIn, sourceName: descriptor.displayName)
        signInButton.title = signedIn ? String(localized: "Sign In Again") : String(localized: "Sign In")
        signInButton.isEnabled = !busy && MetadataAccountPresentation.canSignIn(fields: account.fields, values: values)
        signOutButton.isHidden = !signedIn
        signOutButton.isEnabled = !busy
        for input in fields.values {
            input.isEnabled = !busy
        }
    }

    private var values: AgentCredentials {
        fields.mapValues(\.stringValue)
    }

    // MARK: - Actions

    @objc private func openSignUp(_ sender: NSButton) {
        guard let url = descriptor?.account?.signUpURL else { return }
        links.open(url)
    }

    @objc private func signIn(_ sender: NSButton) {
        guard let agentID = descriptor?.id, signInTask == nil else { return }
        let credentials = values
        messageLabel.stringValue = String(localized: "Signing in…")
        progress.startAnimation(nil)
        signInTask = Task { [weak self] in
            guard let self else { return }
            let result = await accounts.signIn(agentID: agentID, credentials: credentials)
            guard !Task.isCancelled, descriptor?.id == agentID else { return }
            signInTask = nil
            progress.stopAnimation(nil)
            messageLabel.stringValue = MetadataAccountPresentation.message(for: result)
            if result == .signedIn {
                // The secret is in the keychain now; do not leave it on screen.
                for field in descriptor?.account?.fields ?? [] where field.isSecret {
                    fields[field.id]?.stringValue = ""
                }
                onChange?()
            }
            refresh()
        }
        refresh()
    }

    @objc private func signOut(_ sender: NSButton) {
        guard let agentID = descriptor?.id else { return }
        accounts.signOut(agentID: agentID)
        for input in fields.values {
            input.stringValue = ""
        }
        messageLabel.stringValue = String(localized: "Signed out. The saved credentials were removed from your keychain.")
        onChange?()
        refresh()
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        refresh()
    }
}
