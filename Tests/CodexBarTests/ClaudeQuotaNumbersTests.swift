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
    func `Initials use a single letter or a safe account number`() {
        #expect(ClaudeQuotaNumbers.initial(for: "  claude", ordinal: 1, hidden: false) == "C")
        #expect(ClaudeQuotaNumbers.initial(for: "أحمد", ordinal: 2, hidden: false) == "أ")
        #expect(ClaudeQuotaNumbers.initial(for: "Secret", ordinal: 3, hidden: true) == "3")
        #expect(ClaudeQuotaNumbers.initial(for: "", ordinal: 4, hidden: false) == "4")
    }

    @Test
    @MainActor
    func `Inline accounts keep session before weekly and fit three digit readings`() {
        let entry = ClaudeQuotaNumbers.Entry(initial: "S", quota: .init(session: 100, weekly: 6))
        #expect(entry.initial == "S")
        #expect(entry.session == "100")
        #expect(entry.weekly == "6")
        let wide = ClaudeQuotaNumbers.Entry(initial: "W", quota: .init(session: 100, weekly: 100))
        #expect(wide.layout() > entry.layout())
        for count in 4...8 {
            let image = ClaudeQuotaNumbers.image(for: Array(repeating: wide, count: count))
            let minimum = wide.layout(style: .tight) * CGFloat(count) + 5 * CGFloat(count - 1)
            #expect(image.size.width >= minimum)
            #expect(image.size.width <= max(minimum, CGFloat(count * 40)))
            #expect(image.size.height == 22)
        }
    }
}
