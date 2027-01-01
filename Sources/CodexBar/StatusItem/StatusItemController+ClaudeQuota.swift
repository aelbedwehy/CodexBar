import AppKit
import CodexBarCore

enum ClaudeQuotaNumbers {
    struct Column: Equatable {
        let label: String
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

    static func image(for quotas: [ClaudeSessionBar]) -> NSImage {
        let stride: CGFloat = 21
        let size = NSSize(width: max(1, CGFloat(quotas.count) * stride - 2), height: 22)
        return NSImage(size: size, flipped: false) { _ in
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let blue = dark ? NSColor(red: 0.39, green: 0.79, blue: 1, alpha: 1)
                : NSColor(red: 0.01, green: 0.31, blue: 0.71, alpha: 1)
            let purple = dark ? NSColor(red: 0.87, green: 0.68, blue: 1, alpha: 1)
                : NSColor(red: 0.47, green: 0.12, blue: 0.65, alpha: 1)
            let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
            for (index, quota) in quotas.enumerated() {
                let center = CGFloat(index) * stride + (stride - 2) / 2
                for (value, color, y) in [(quota.session, blue, 16.5), (quota.weekly, purple, 5.5)] {
                    let text = NSAttributedString(string: self.digits(value), attributes: [
                        .font: font, .foregroundColor: value == nil ? NSColor.secondaryLabelColor : color,
                    ])
                    text.draw(at: NSPoint(
                        x: round(center - text.size().width / 2),
                        y: round(y - text.size().height / 2)))
                }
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
                quota: readings[account.id] ?? ClaudeSessionBar(session: nil, weekly: nil),
                nextReset: reset)
        }
        guard force || self.claudeQuotaDisplay != columns else { return false }
        guard !columns.isEmpty else {
            self.removeClaudeQuota()
            return true
        }
        self.claudeQuotaDisplay = columns
        self.claudeQuotaImage = ClaudeQuotaNumbers.image(for: columns.map(\.quota))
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
        item.length = image.size.width + 10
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
