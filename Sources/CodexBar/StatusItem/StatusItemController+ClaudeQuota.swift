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
        guard let item = self.claudeQuotaItem else { return }
        self.claudeQuotaItem = nil
        self.removeStatusItemPreservingPlacement(item)
    }

    func renderClaudeQuota(force: Bool = false) {
        guard !SettingsStore.isRunningTests, !self.hasPreparedForAppShutdown else { return }
        guard self.settings.claudeQuotaPreset, self.store.isEnabled(.claude),
              self.settings.effectiveSelectedTokenAccount(for: .claude) != nil
        else {
            self.removeClaudeQuota()
            return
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
        guard !columns.isEmpty else { return self.removeClaudeQuota() }
        guard force || self.claudeQuotaDisplay != columns else { return }
        self.claudeQuotaDisplay = columns
        let item = self.claudeQuotaItem ?? Self.makeStatusItem(
            create: self.statusBar.statusItem(withLength:),
            identity: .claudeQuota,
            defaults: self.settings.userDefaults,
            legacyDefaultItemIndex: nil,
            onCreated: { self.claudeQuotaItem = $0 })
        let summary = columns.map(\.summary).joined(separator: "\n")
        let image = ClaudeQuotaNumbers.image(for: columns.map(\.quota))
        item.length = image.size.width + 10
        item.button?.imagePosition = .imageOnly
        item.button?.image = image
        item.button?.toolTip = summary
        item.button?.setAccessibilityTitle("Claude")
        item.button?.setAccessibilityValue(summary)
        item.button?.target = self
        item.button?.action = #selector(self.openClaudeQuota)
        self.claudeQuotaResetTask?.cancel()
        if let reset = columns.compactMap(\.nextReset).min() {
            self.claudeQuotaResetTask = Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(for: .seconds(reset.timeIntervalSince(now)))
                } catch { return }
                self?.renderClaudeQuota()
            }
        }
    }

    @objc private func openClaudeQuota() {
        if self.shouldMergeIcons {
            self.settings.mergedMenuLastSelectedWasOverview = false
            self.selectedMenuProvider = UsageProvider.claude.instanceID
            self.lastMenuProvider = UsageProvider.claude.instanceID
            self.refreshProviderSelectionDependentUI()
            self.openMenuFromShortcut()
        } else {
            self.statusItems[UsageProvider.claude.instanceID]?.button?.performClick(nil)
        }
    }
}
