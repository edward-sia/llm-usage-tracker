import AppKit
import LLMUsageBarCore

/// Owns the NSStatusItem: renders the title/tooltip from FetchState and builds the click menu.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate, NSViewToolTipOwner {
    private let statusItem: NSStatusItem
    private let poller: UsagePoller<ClaudeUsageSnapshot, String>
    private let creditsPoller: UsagePoller<OpenRouterCreditsSnapshot, String>
    private let chatGPTPoller: UsagePoller<ChatGPTUsageSnapshot, ChatGPTCredentials>
    private let preferences: Preferences
    private let menu = NSMenu()
    private var state: FetchState<ClaudeUsageSnapshot> = .idle
    private var creditsState: FetchState<OpenRouterCreditsSnapshot> = .idle
    private var chatGPTState: FetchState<ChatGPTUsageSnapshot> = .idle
    private var isMenuOpen = false
    private weak var compactnessSlider: CompactnessSlider?
    private var menuUpdatePending = false

    init(poller: UsagePoller<ClaudeUsageSnapshot, String>,
         creditsPoller: UsagePoller<OpenRouterCreditsSnapshot, String>,
         chatGPTPoller: UsagePoller<ChatGPTUsageSnapshot, ChatGPTCredentials>,
         preferences: Preferences) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.poller = poller
        self.creditsPoller = creditsPoller
        self.chatGPTPoller = chatGPTPoller
        self.preferences = preferences
        super.init()

        statusItem.autosaveName = "LLMUsageBar"
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        statusItem.behavior = []
        poller.onChange = { [weak self] state in self?.render(state) }
        creditsPoller.onChange = { [weak self] creditsState in
            guard let self else { return }
            self.creditsState = creditsState
            self.render(self.state)
        }
        chatGPTPoller.onChange = { [weak self] chatGPTState in
            guard let self else { return }
            self.chatGPTState = chatGPTState
            self.render(self.state)
        }
        render(.idle)
    }

    // MARK: Rendering

    private func titleGroups() -> [StatusTitle.Group] {
        var groups: [StatusTitle.Group] = []
        if preferences.showClaudeUsage {
            // Claude drops out of the title when it has nothing to say, the same as the other
            // two. It used to sit there reading "not signed in" even when ChatGPT and OpenRouter
            // were working, which made one provider's missing login look like the app's.
            let segments = Formatting.claudeTitleSegments(for: state)
            if !segments.isEmpty {
                groups.append(StatusTitle.Group(name: "Claude", icon: ProviderIcons.claude(), segments: segments))
            }
        }
        if preferences.showChatGPTUsage {
            // The logo identifies the provider, so the window labels ("5h", "W") are the only text.
            let segments = Formatting.chatGPTTitleSegments(for: chatGPTState)
            if !segments.isEmpty {
                groups.append(StatusTitle.Group(name: "ChatGPT", icon: ProviderIcons.openAI(), segments: segments))
            }
        }
        if preferences.showOpenRouterCredits {
            // The logo stands in for the old "OR" text label.
            let segments = Formatting.openRouterTitleSegments(for: creditsState, includeShortLabel: false)
            if !segments.isEmpty {
                groups.append(StatusTitle.Group(name: "OpenRouter", icon: ProviderIcons.openRouter(), segments: segments))
            }
        }
        return groups
    }

    /// Why the title came out empty. Only consulted when it did. One entry per provider the user
    /// has switched on; the decision itself lives in Core so it is unit-tested.
    private func emptyTitle() -> Formatting.EmptyTitle {
        var loading: [Bool] = []
        if preferences.showClaudeUsage { loading.append(state == .idle) }
        if preferences.showChatGPTUsage { loading.append(chatGPTState == .idle) }
        if preferences.showOpenRouterCredits { loading.append(creditsState == .idle) }
        return Formatting.emptyTitle(loadingByVisibleProvider: loading)
    }

    /// Called when a poller's state or a display preference changes. There is no
    /// appearance observer here: the icons follow light/dark on their own (see
    /// `ProviderIcons.tinted`). Watching the button's `effectiveAppearance` to re-render looks
    /// harmless but spins the CPU at 100%, because AppKit flips that same appearance while
    /// rasterizing the status item's menu bar snapshot — so the observer re-renders, the new
    /// title dirties the button, AppKit redraws the snapshot, and the observer fires again.
    private func render(_ state: FetchState<ClaudeUsageSnapshot>) {
        self.state = state
        renderTitle()
        if isMenuOpen { rebuildMenu() }
    }

    /// Slider actions redraw the status item alone. Rebuilding the menu here would
    /// remove the very control tracking the pointer.
    private func renderTitle() {
        guard let button = statusItem.button else { return }
        let groups = titleGroups()
        let fallback = emptyTitle()
        button.attributedTitle = StatusTitle.render(
            groups: groups, compactness: preferences.compactness, whenEmpty: fallback
        )
        button.setAccessibilityLabel(StatusTitle.accessibilityLabel(groups: groups, whenEmpty: fallback))
        // Re-added on every render so the tracking rect follows the title's width. The tooltip
        // text itself is computed lazily in `view(_:stringForToolTip:point:userData:)` at hover
        // time, so the "Updated N s ago" text is never stale between polls.
        button.removeAllToolTips()
        button.addToolTip(button.bounds, owner: self, userData: nil)
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        guard preferences.showClaudeUsage || preferences.showChatGPTUsage || preferences.showOpenRouterCredits else {
            return "Every provider is hidden. Show one again from this menu."
        }
        // A hidden provider goes in as .idle, which Formatting treats as nothing to say.
        return Formatting.tooltip(
            claude: preferences.showClaudeUsage ? state : .idle,
            chatGPT: preferences.showChatGPTUsage ? chatGPTState : .idle,
            openRouter: preferences.showOpenRouterCredits ? creditsState : .idle,
            now: Date()
        )
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildMenu()
    }

    func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
        // Fetch the moment the user looks, so the panel shows current numbers instead of
        // whatever the last background tick left (which App Nap can delay by minutes). This is
        // opportunistic: it does nothing during a 429 backoff, and nothing if the numbers are
        // already fresh, so reopening the menu repeatedly does not hammer the rate-limited
        // endpoints. Each poller applies its own freshness window. The open menu updates itself
        // when a fetch returns (see `render`). Providers the user turned off are not fetched.
        if preferences.showClaudeUsage { Task { await poller.refreshIfStale(trigger: .menuOpen) } }
        if preferences.showChatGPTUsage { Task { await chatGPTPoller.refreshIfStale(trigger: .menuOpen) } }
        if preferences.showOpenRouterCredits { Task { await creditsPoller.refreshIfStale(trigger: .menuOpen) } }
    }

    func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
        menuUpdatePending = false
    }

    /// True when some visible provider already has numbers on screen.
    private var anyVisibleSnapshot: Bool {
        (preferences.showClaudeUsage && state.snapshot != nil)
            || (preferences.showChatGPTUsage && chatGPTState.snapshot != nil)
            || (preferences.showOpenRouterCredits && creditsState.snapshot != nil)
    }

    /// True when the menu already says something for itself: numbers from a visible provider, or
    /// a real failure, which is a line that appears regardless.
    ///
    /// Not having credentials for a given provider is the normal state on most Macs, so that line
    /// is noise beside anything else worth reading — it earns a place only when the menu would
    /// otherwise not explain itself. That gate now covers Claude too, so only a real failure
    /// counts here for any of the three.
    private var menuExplainsItself: Bool {
        anyVisibleSnapshot
            || (preferences.showClaudeUsage && isFailure(state.error))
            || (preferences.showChatGPTUsage && isFailure(chatGPTState.error))
            || (preferences.showOpenRouterCredits && isFailure(creditsState.error))
    }

    /// An error other than "no credentials found".
    private func isFailure(_ error: UsageError?) -> Bool {
        guard let error else { return false }
        return error != .notSignedIn
    }

    private func rebuildMenu() {
        // A poll can complete inside the slider's nested event loop.
        guard compactnessSlider?.isDragging != true else {
            menuUpdatePending = true
            return
        }
        menuUpdatePending = false
        menu.removeAllItems()
        let now = Date()
        let mono = NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        let showClaude = preferences.showClaudeUsage
        let showChatGPT = preferences.showChatGPTUsage
        let showOpenRouter = preferences.showOpenRouterCredits

        if showClaude, let error = state.error,
           error != .notSignedIn || !menuExplainsItself {
            addDisabled(Formatting.claudeErrorMessage(error, last: state.snapshot, now: now))
            menu.addItem(.separator())
        }
        if showChatGPT, let chatGPTError = chatGPTState.error,
           chatGPTError != .notSignedIn || !menuExplainsItself {
            addDisabled(Formatting.chatGPTErrorMessage(chatGPTError, last: chatGPTState.snapshot, now: now))
            menu.addItem(.separator())
        }
        if showOpenRouter, let creditsError = creditsState.error,
           creditsError != .notSignedIn || !menuExplainsItself {
            addDisabled(Formatting.openRouterErrorMessage(creditsError, last: creditsState.snapshot, now: now))
            menu.addItem(.separator())
        }

        // Claude and ChatGPT rows share one label column so their percentages line up.
        let claudeRows = showClaude ? state.snapshot.map { Formatting.claudeMenuRows(for: $0, now: now) } ?? [] : []
        let chatGPTRows = showChatGPT ? chatGPTState.snapshot.map { Formatting.chatGPTMenuRows(for: $0, now: now) } ?? [] : []
        let labelWidth = (claudeRows + chatGPTRows).map(\.label.count).max() ?? 0

        for row in claudeRows {
            addMonospaced(Formatting.menuLine(row, labelWidth: labelWidth), font: mono)
        }
        if showChatGPT, let chatGPTSnapshot = chatGPTState.snapshot {
            if !claudeRows.isEmpty { menu.addItem(.separator()) }
            if let planLine = Formatting.chatGPTPlanLine(for: chatGPTSnapshot) {
                addMonospaced(planLine, font: mono)
            }
            for row in chatGPTRows {
                addMonospaced(Formatting.menuLine(row, labelWidth: labelWidth), font: mono)
            }
        }
        if showOpenRouter, let creditsSnapshot = creditsState.snapshot {
            if !claudeRows.isEmpty || !chatGPTRows.isEmpty { menu.addItem(.separator()) }
            addMonospaced(Formatting.openRouterMenuLine(for: creditsSnapshot), font: mono)
        }

        let visibleSnapshotDate = (showClaude ? state.snapshot?.fetchedAt : nil)
            ?? (showChatGPT ? chatGPTState.snapshot?.fetchedAt : nil)
            ?? (showOpenRouter ? creditsState.snapshot?.fetchedAt : nil)
        if let updatedAt = visibleSnapshotDate {
            menu.addItem(.separator())
            addDisabled("Updated \(Formatting.agoText(since: updatedAt, now: now))")
        } else if !showClaude && !showChatGPT && !showOpenRouter {
            addDisabled("Every provider is hidden")
            menu.addItem(.separator())
        } else if !anyVisibleError {
            // Every visible provider is still on its first fetch.
            addDisabled("Loading…")
            menu.addItem(.separator())
        }

        addMenuActions(showClaude: showClaude, showChatGPT: showChatGPT, showOpenRouter: showOpenRouter)
    }

    private func addMenuActions(showClaude: Bool, showChatGPT: Bool, showOpenRouter: Bool) {
        if showClaude || showChatGPT || showOpenRouter {
            addAction("Refresh", #selector(refreshNow), key: "r")
        }
        if showClaude {
            addAction("Open usage page (claude.ai)", #selector(openUsagePage))
        }
        if showChatGPT, chatGPTState.snapshot != nil || chatGPTState.error.map({ $0 != .notSignedIn }) == true {
            addAction("Open usage page (chatgpt.com)", #selector(openChatGPTUsagePage))
        }
        if showOpenRouter, creditsState.snapshot != nil || creditsState.error.map({ $0 != .notSignedIn }) == true {
            addAction("Open credits page (openrouter.ai)", #selector(openCreditsPage))
        }
        menu.addItem(.separator())

        let claudeToggle = addAction("Show Claude subscription", #selector(toggleClaudeUsage))
        claudeToggle.state = showClaude ? .on : .off
        let chatGPTToggle = addAction("Show ChatGPT subscription", #selector(toggleChatGPTUsage))
        chatGPTToggle.state = showChatGPT ? .on : .off
        let openRouterToggle = addAction("Show OpenRouter credits", #selector(toggleOpenRouterCredits))
        openRouterToggle.state = showOpenRouter ? .on : .off
        menu.addItem(.separator())

        let login = addAction("Launch at login", #selector(toggleLaunchAtLogin))
        login.state = preferences.launchAtLogin ? .on : .off

        addCompactnessControl()
        addRefreshIntervalMenu()
        menu.addItem(.separator())

        let quit = NSMenuItem(title: "Quit LLM Usage Bar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
    }

    private func addCompactnessControl() {
        let layoutItem = NSMenuItem(title: "Compactness", action: nil, keyEquivalent: "")
        let control = CompactnessControl(position: preferences.compactness) { [weak self] position in
            guard let self else { return }
            self.preferences.compactness = position
            self.renderTitle()
        }
        compactnessSlider = control.slider
        control.slider.onDragEnd = { [weak self] in
            guard let self, self.isMenuOpen, self.menuUpdatePending else { return }
            self.rebuildMenu()
        }
        layoutItem.view = control
        menu.addItem(layoutItem)
    }

    private func addRefreshIntervalMenu() {
        let intervalItem = NSMenuItem(title: "Refresh interval", action: nil, keyEquivalent: "")
        intervalItem.isEnabled = true
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for option in Preferences.intervalOptions {
            let item = NSMenuItem(title: option.title, action: #selector(selectInterval(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = option.seconds
            item.state = option.seconds == preferences.refreshInterval ? .on : .off
            submenu.addItem(item)
        }
        intervalItem.submenu = submenu
        menu.addItem(intervalItem)
    }

    /// True when a visible provider already put an error line in the menu, so "Loading…" would
    /// contradict it.
    private var anyVisibleError: Bool {
        (preferences.showClaudeUsage && state.error != nil)
            || (preferences.showChatGPTUsage && chatGPTState.error != nil)
            || (preferences.showOpenRouterCredits && creditsState.error != nil)
    }

    private func addDisabled(_ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    private func addMonospaced(_ title: String, font: NSFont) {
        let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        item.attributedTitle = NSAttributedString(string: title, attributes: [.font: font])
        item.isEnabled = false
        menu.addItem(item)
    }

    @discardableResult
    private func addAction(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = true
        menu.addItem(item)
        return item
    }

    // MARK: Actions

    @objc private func refreshNow() {
        if preferences.showClaudeUsage { Task { await poller.refresh(trigger: .manual) } }
        if preferences.showChatGPTUsage { Task { await chatGPTPoller.refresh(trigger: .manual) } }
        if preferences.showOpenRouterCredits { Task { await creditsPoller.refresh(trigger: .manual) } }
    }

    /// Turning a provider off stops its poller (no more requests) and re-renders the title
    /// without its segments. Turning it back on starts the poller, which fetches immediately.
    @objc private func toggleClaudeUsage() {
        preferences.showClaudeUsage.toggle()
        if preferences.showClaudeUsage { poller.start() } else { poller.stop() }
        render(state)
    }

    @objc private func toggleChatGPTUsage() {
        preferences.showChatGPTUsage.toggle()
        if preferences.showChatGPTUsage { chatGPTPoller.start() } else { chatGPTPoller.stop() }
        render(state)
    }

    @objc private func toggleOpenRouterCredits() {
        preferences.showOpenRouterCredits.toggle()
        if preferences.showOpenRouterCredits { creditsPoller.start() } else { creditsPoller.stop() }
        render(state)
    }

    @objc private func openUsagePage() {
        NSWorkspace.shared.open(Formatting.claudeUsagePageURL)
    }

    @objc private func openChatGPTUsagePage() {
        NSWorkspace.shared.open(Formatting.chatGPTUsagePageURL)
    }

    @objc private func openCreditsPage() {
        NSWorkspace.shared.open(Formatting.openRouterCreditsPageURL)
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            try preferences.setLaunchAtLogin(!preferences.launchAtLogin)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Could not change Launch at login"
            alert.informativeText = "This only works when the app runs from an installed bundle (run `make install` and start /Applications/LLMUsageBar.app).\n\n\(error.localizedDescription)"
            alert.alertStyle = .warning
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func selectInterval(_ sender: NSMenuItem) {
        guard let seconds = sender.representedObject as? TimeInterval else { return }
        preferences.refreshInterval = seconds
        poller.interval = seconds
        creditsPoller.interval = seconds
        // The ChatGPT poller clamps this to its own floor; see UsagePoller.minimumInterval.
        chatGPTPoller.interval = seconds
    }
}
