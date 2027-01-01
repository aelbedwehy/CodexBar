import AppKit
import Testing
@testable import CodexBar

struct ClaudeQuotaNumbersTests {
    @Test
    func `The menu bar shows only remaining digits and distinguishes missing from zero`() {
        #expect(ClaudeQuotaNumbers.digits(0) == "0")
        #expect(ClaudeQuotaNumbers.digits(100) == "100")
        #expect(ClaudeQuotaNumbers.digits(92.6) == "93")
        for value: Double? in [nil, -1, 101, .nan] {
            #expect(ClaudeQuotaNumbers.digits(value) == "—")
        }
    }

    @Test
    @MainActor
    func `The Claude preset renders every account beyond the six row menu limit`() {
        for count in 4...8 {
            let quotas = Array(repeating: ClaudeSessionBar(session: 100, weekly: 0), count: count)
            let image = ClaudeQuotaNumbers.image(for: quotas)
            #expect(image.size.width == CGFloat(21 * count - 2))
            #expect(image.size.height == 22)
        }
    }
}
