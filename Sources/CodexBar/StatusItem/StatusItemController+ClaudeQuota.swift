import AppKit
import CodexBarCore

enum ClaudeQuotaNumbers {
    struct Column: Equatable {
        let label: String
        let initial: String
        let quota: ClaudeSessionBar
        let nextReset: Date?

        var summary: String {
            self.label + "   " + self.quota.description
        }
    }

    static func digits(_ value: Double?) -> String {
        guard let value, (0...100).contains(value) else { return "—" }
        return String(Int(value.rounded()))
    }

    static func initial(for label: String, ordinal: Int, hidden: Bool) -> String {
        guard !hidden, let first = label.first(where: { $0.isLetter || $0.isNumber }) else {
            return String(ordinal)
        }
        return String(first.uppercased().prefix(1))
    }

    /// Keep the account initial and its two readings together in left-to-right order.
    struct Entry {
        let initial: String
        let session: String
        let weekly: String

        init(initial: String, quota: ClaudeSessionBar) {
            self.initial = initial
            self.session = ClaudeQuotaNumbers.digits(quota.session)
            self.weekly = ClaudeQuotaNumbers.digits(quota.weekly)
        }

        @discardableResult
        func layout(at start: CGFloat = 0, style: Style = .regular, colors: [NSColor]? = nil) -> CGFloat {
            let digits = NSFont.systemFont(ofSize: style == .tight ? 9.5 : 10, weight: .semibold, width: style.width)
            let letter = NSFont.systemFont(ofSize: style == .tight ? 10 : 11, weight: .bold, width: style.width)
            let runs = [(self.initial, letter), (self.session, digits), ("/", digits), (self.weekly, digits)]
            var x = start
            for (index, run) in runs.enumerated() {
                let (value, font) = run
                if index == 1 { x += style == .tight ? 1 : 2 }
                let width = ceil((value as NSString).size(withAttributes: [.font: font]).width)
                if let colors {
                    let color = value == "—" ? NSColor.secondaryLabelColor : colors[index]
                    let baseline: CGFloat = 7
                    (value as NSString).draw(
                        at: NSPoint(x: x, y: baseline + floor(font.descender)),
                        withAttributes: [.font: font, .foregroundColor: color])
                }
                x += width
            }
            return x
        }
    }

    enum Style: CaseIterable {
        case regular, narrow, tight

        var width: NSFont.Width {
            switch self {
            case .regular: .standard
            case .narrow: .condensed
            case .tight: .compressed
            }
        }

        var gap: CGFloat {
            self == .tight ? 5 : 7
        }

        func measuredWidth(_ entries: [Entry]) -> CGFloat {
            entries.reduce(CGFloat.zero) { $0 + $1.layout(style: self) + self.gap } - self.gap
        }
    }

    static func image(for entries: [Entry]) -> NSImage {
        // Prefer normal glyphs. Bound the average width as readings grow from 0 to 100.
        let budget = CGFloat(entries.count) * 40
        let style = Style.allCases.first { $0.measuredWidth(entries) <= budget } ?? .tight
        let gap = style.gap
        let size = NSSize(width: max(1, style.measuredWidth(entries)), height: 22)
        return NSImage(size: size, flipped: false) { _ in
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            // Adapt Claude's orange for small menu bar digits against both appearances.
            let orange = dark ? NSColor(red: 1, green: 0.61, blue: 0.40, alpha: 1)
                : NSColor(red: 0.72, green: 0.27, blue: 0.08, alpha: 1)
            let ink: NSColor = dark ? .white : .black
            let colors = [ink, orange, ink.withAlphaComponent(0.5), ink]
            var x: CGFloat = 0
            for (index, entry) in entries.enumerated() {
                if index > 0 {
                    ink.withAlphaComponent(0.19).setFill()
                    NSRect(x: x + (gap - 1) / 2, y: 5, width: 1, height: 12).fill()
                    x += gap
                }
                x = entry.layout(at: x, style: style, colors: colors)
            }
            return true
        }
    }
}

extension StatusItemController {
    func removeClaudeQuota() {
        self.claudeQuotaResetTask?.cancel()
        self.claudeQuotaResetTask = nil
        self.claudeQuotaDisplay = []
        self.claudeQuotaImage = nil
        self.claudeQuotaButton?.toolTip = nil
        self.claudeQuotaButton?.setAccessibilityValue(nil)
        self.claudeQuotaButton = nil
    }

    /// Build the image on account changes, never on individual animation frames.
    @discardableResult
    func prepareClaudeQuota(force: Bool = false) -> Bool {
        guard !SettingsStore.isRunningTests, !self.hasPreparedForAppShutdown else { return false }
        guard self.settings.claudeQuotaPreset, self.store.isEnabled(.claude),
              self.settings.effectiveSelectedTokenAccount(for: .claude) != nil
        else {
            guard self.claudeQuotaImage != nil else { return false }
            self.removeClaudeQuota()
            return true
        }
        let accounts = self.settings.tokenAccounts(for: .claude)
        let snapshots = self.store.validTokenAccountSnapshots(provider: .claude, accounts: accounts)
        let now = Date()
        let readings = ClaudeSessionBar.readings(snapshots, now: now)
        let columns = accounts.enumerated().map { index, account in
            let label = PersonalInfoRedactor.redactAccountLabel(
                account.displayName, isEnabled: self.settings.hidePersonalInfo, ordinal: .init(index + 1))
            let snapshot = snapshots.first { $0.id == account.id }?.snapshot
            let reset = [snapshot?.primary?.resetsAt, snapshot?.secondary?.resetsAt]
                .compactMap(\.self).filter { $0 > now }.min()
            return ClaudeQuotaNumbers.Column(
                label: label,
                initial: ClaudeQuotaNumbers.initial(
                    for: label, ordinal: index + 1, hidden: self.settings.hidePersonalInfo),
                quota: readings[account.id] ?? ClaudeSessionBar(session: nil, weekly: nil),
                nextReset: reset)
        }
        guard force || self.claudeQuotaDisplay != columns else { return false }
        guard !columns.isEmpty else {
            self.removeClaudeQuota()
            return true
        }
        self.claudeQuotaDisplay = columns
        self.claudeQuotaImage = ClaudeQuotaNumbers.image(for: columns.map {
            .init(initial: $0.initial, quota: $0.quota)
        })
        self.claudeQuotaResetTask?.cancel()
        if let reset = columns.compactMap(\.nextReset).min() {
            self.claudeQuotaResetTask = Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(for: .seconds(reset.timeIntervalSince(now)))
                } catch { return }
                self?.updateIcons()
            }
        }
        return true
    }

    /// Preserve the original status item's menu, autosave name and accessibility identity.
    func applyClaudeQuota(to item: NSStatusItem) -> Bool? {
        guard let image = self.claudeQuotaImage, let button = item.button else { return nil }
        if button.image === image, self.claudeQuotaButton === button { return true }
        if self.claudeQuotaButton !== button {
            self.claudeQuotaButton?.toolTip = nil
            self.claudeQuotaButton?.setAccessibilityValue(nil)
            self.claudeQuotaButton = button
        }
        if item === self.statusItem {
            self.lastAppliedMergedIconRenderSignature = nil
        } else {
            self.lastAppliedProviderIconRenderSignatures[UsageProvider.claude.instanceID] = nil
        }
        let summary = self.claudeQuotaDisplay.map(\.summary).joined(separator: "\n")
        item.length = image.size.width + 6
        button.title = ""
        button.imagePosition = .imageOnly
        button.image = image
        button.toolTip = summary
        button.setAccessibilityHelp(nil)
        button.setAccessibilityValue(summary)
        button.setAccessibilityTitle(Self.statusItemAccessibilityTitle(
            isDebugApp: Self.isDebugApp(bundleIdentifier: Bundle.main.bundleIdentifier)))
        return false
    }
}
