import Testing
@testable import DynamicNotiCore

@Suite("Text Shortcut Tests")
struct TextShortcutTests {
    private func engine(_ pairs: [(String, String)]) -> VietnameseTelexEngine {
        var engine = VietnameseTelexEngine()
        engine.shortcuts = TextShortcut.table(from: pairs.map { TextShortcut(abbreviation: $0.0, expansion: $0.1) })
        return engine
    }

    @Test("Expands whole words before spaces and punctuation, keeping capitalisation")
    func expands() {
        var engine = engine([("ko", "không"), ("đc", "được"), ("hn", "Hà Nội"), ("us", "Hoa Kỳ")])
        #expect(engine.processSequence("tooi ko bieets, ko! (ko) ") == "tôi không biết, không! (không) ")
        #expect(engine.processSequence("Ko KO ddc DDC hn ") == "Không KHÔNG được ĐƯỢC Hà Nội ")
        #expect(engine.processSequence("us ") == "Hoa Kỳ ")
        #expect(engine.processSequence("ko\nko") == "không\nko")
    }

    @Test("Leaves longer words, addresses and edited text alone")
    func leavesOtherTextAlone() {
        var engine = engine([("ko", "không")])
        let untouched = "kon tokyo abc.ko a.ko ko/ko 8ko @ko ko_a ko8 "
        #expect(engine.processSequence(untouched) == untouched)
        // Backspacing into the previous word makes the new letters part of it
        #expect(engine.processSequence("ban \u{8}ko ") == "banko ")
        // Correcting the abbreviation itself still works
        #expect(engine.processSequence("kp\u{8}o ") == "không ")
        #expect(engine.processSequence("x\u{8}ko ") == "không ")
    }

    @Test("Ignores rows that are incomplete or cannot be typed as one word")
    func validatesRows() {
        let table = TextShortcut.table(from: [
            TextShortcut(abbreviation: " Ko ", expansion: " không "),
            TextShortcut(abbreviation: "ko", expansion: "khác"),
            TextShortcut(abbreviation: "", expansion: "x"),
            TextShortcut(abbreviation: "a b", expansion: "x"),
            TextShortcut(abbreviation: "b1", expansion: "x"),
            TextShortcut(abbreviation: "vs", expansion: "  ")
        ])
        #expect(table == ["ko": "không"])
        var plain = VietnameseTelexEngine()
        #expect(plain.processSequence("ko dc ") == "ko dc ")
    }
}
