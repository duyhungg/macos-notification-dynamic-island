import Foundation

/// Action returned by `VietnameseTelexEngine` for each keystroke.
public enum TelexKeyAction: Sendable, Equatable {
    /// Let the operating system deliver the keystroke unchanged.
    case passThrough
    /// Suppress the raw keystroke, send `backspaces` Delete keys, then type `replacement` (precomposed NFC Unicode).
    case replace(backspaces: Int, replacement: String)
}

/// Pure-Swift Vietnamese Telex Input Method Engine (NFC Unicode).
///
/// Features:
/// - Full Telex vowel modifiers (`aa → â`, `ee → ê`, `oo → ô`, `aw → ă`, `ow → ơ`, `uw → ư`, `uow/uo+w → ươ`, `dd → đ` also when apart: `dod → đo`, `[ → ư`, `] → ơ`)
/// - Full Telex tone marks (`s`: sắc, `f`: huyền, `r`: hỏi, `x`: ngã, `j`: nặng, `z`: xóa dấu)
/// - Dynamic tone repositioning as the syllable grows (`hoà` + `n` → `hoàn`, `tuý` + `e` + `e` + `t` → `tuyết`)
/// - Modern (`hoà, khoẻ, tuý`) & Traditional (`hòa, khỏe, túy`) tone placement support
/// - Double-tap undo (`ss → s` except in English words such as `password`, `ww → w`, `dd → d`, `aa → a`, `[[ → [`, `]] → ]`)
/// - Informal chat spelling: stretched endings (`hừmmm`, `điiii`, `quáaaa`) and `z`/`dz` onsets (`zậy`, `dzô`)
/// - Vietnamese Syllable Validator that automatically restores English words (`word`, `browser`, `push`, `swift`, `class`, `update`…)
public struct VietnameseTelexEngine: Sendable {
    public enum Tone: Int, Sendable, Equatable, CaseIterable {
        case none = 0
        case acute = 1   // sắc (s)
        case grave = 2   // huyền (f)
        case hook = 3    // hỏi (r)
        case tilde = 4   // ngã (x)
        case dot = 5     // nặng (j)
    }

    public enum CharModifier: Sendable, Equatable {
        case none
        case circumflex // ^ (â, ê, ô)
        case breve      // ă
        case horn       // ơ, ư
        case stroke     // đ
    }

    private struct LetterSlot: Sendable, Equatable {
        var base: Character       // lowercase ascii 'a'...'z'
        var isUppercase: Bool
        var modifier: CharModifier
    }

    private enum LastTransform: Sendable, Equatable {
        case none
        case tone(Tone, triggerKey: Character)
        case circumflex(slotIndex: Int, triggerKey: Character)
        case stroke(slotIndex: Int, triggerKey: Character)
        case hornBreve(previousSlots: [LetterSlot], triggerKey: Character)
        case bracketVowel(rawBracket: Character)
    }

    public var modernTonePlacement: Bool
    public var autoRestoreEnglish: Bool
    /// Lowercased abbreviation → expansion, from `TextShortcut.table(from:)`.
    public var shortcuts: [String: String] = [:]

    private var rawKeys: [Character] = []
    private var slots: [LetterSlot] = []
    private var tone: Tone = .none
    private var escapedToRaw: Bool = false
    private var lastTransform: LastTransform = .none
    /// Number of trailing slots that merely repeat the final letter of an already accented syllable (`hừm` + `mm` → 2).
    private var stretchCount: Int = 0
    /// Every key of a word whose far-away "đ" was just undone ("dadd"), in case it turns out to be English ("daddy").
    private var keysBeforeStrokeUndo: [Character]?
    /// Every key of a word whose tone was just undone by a double letter ("pass"), in case it is English ("password").
    private var keysWithDoubledTone: [Character]?
    /// True when the current word continues earlier text ("a.ko", "8ko"), so it must not expand as an abbreviation.
    private var continuesEarlierText = false
    public private(set) var displayedText: String = ""

    public init(modernTonePlacement: Bool = true, autoRestoreEnglish: Bool = true) {
        self.modernTonePlacement = modernTonePlacement
        self.autoRestoreEnglish = autoRestoreEnglish
    }

    public var isEmpty: Bool {
        displayedText.isEmpty && rawKeys.isEmpty
    }

    /// Resets the current word buffer (call on Space, Enter, Tab, arrows, mouse click, or app switch).
    public mutating func reset() {
        rawKeys.removeAll(keepingCapacity: true)
        slots.removeAll(keepingCapacity: true)
        tone = .none
        escapedToRaw = false
        lastTransform = .none
        stretchCount = 0
        keysBeforeStrokeUndo = nil
        keysWithDoubledTone = nil
        continuesEarlierText = false
        displayedText = ""
    }

    /// Updates internal word state when the user presses Backspace, letting the native OS Backspace pass through.
    public mutating func processBackspace() -> TelexKeyAction {
        guard !displayedText.isEmpty else {
            // Deleting back into text this engine no longer tracks
            reset()
            continuesEarlierText = true
            return .passThrough
        }

        let shortened = String(displayedText.dropLast())
        if shortened.isEmpty {
            let wasContinuing = continuesEarlierText
            reset()
            continuesEarlierText = wasContinuing
            return .passThrough
        }

        rebuildFromDisplayed(shortened)
        return .passThrough
    }

    /// Processes a single printable character typed by the user (without Command/Control/Option modifiers).
    public mutating func processKey(_ ch: Character) -> TelexKeyAction {
        // Bracket shortcuts '[' -> 'ư', ']' -> 'ơ' (and '{' -> 'Ư', '}' -> 'Ơ')
        if ch == "[" || ch == "]" || ch == "{" || ch == "}" {
            return processBracketKey(ch)
        }

        guard ch.isASCII, ch.isLetter else {
            // Non-letter punctuation/space/number ends the current word cleanly
            let typed = String(rawKeys)
            let shown = displayedText
            reset()
            continuesEarlierText = ch == "." || Self.joinsWords(ch)
            if ch == "'", autoRestoreEnglish, shown != typed, Self.englishBeforeApostrophe.contains(typed.lowercased()) {
                return Self.computeDiffAction(old: shown, new: typed + "'", typedChar: ch)
            }
            return .passThrough
        }

        let oldDisplayed = displayedText
        rawKeys.append(ch)

        if escapedToRaw {
            lastTransform = .none
            if let keys = keysBeforeStrokeUndo {
                keysBeforeStrokeUndo = nil
                // "dadd" shows "dad", but "daddy" and "diddle" need both; "didn't" and "dads" do not
                if ch.lowercased() != "n", ch.lowercased() != "s" {
                    rawKeys = keys + [ch]
                    displayedText = String(rawKeys)
                    return Self.computeDiffAction(old: oldDisplayed, new: displayedText, typedChar: ch)
                }
            }
            if let keys = keysWithDoubledTone {
                keysWithDoubledTone = keys + [ch]
                displayedText = textAfterToneUndo
                return Self.computeDiffAction(old: oldDisplayed, new: displayedText, typedChar: ch)
            }
            displayedText.append(ch)
            return .passThrough
        }

        let lower = Character(ch.lowercased())
        let isUpper = ch.isUppercase

        var consumedAsTransform = false
        let previousTone = tone
        let previousStretch = stretchCount
        var isAmbiguousStretch = false

        // 0. Stretching an accented final vowel keeps its tone instead of undoing it: "quas" + "aaa" -> "quáaa"
        if tone != .none, let lastIdx = slots.indices.last, slots[lastIdx].base == lower {
            if case .circumflex(let idx, _) = lastTransform, idx == lastIdx {
                slots[idx].modifier = .none
                appendStretchedSlot(lower, isUpper: isUpper)
                consumedAsTransform = true
            } else if stretchCount > 0, Self.isVowelBase(lower) {
                appendStretchedSlot(lower, isUpper: isUpper)
                consumedAsTransform = true
            }
        }

        // 1. Double-tap Undo checks
        if lower == "d", case .stroke(let idx, _) = lastTransform, idx < slots.count - 1 {
            // "did" -> "đi", then one more 'd' gives "did"
            keysBeforeStrokeUndo = rawKeys
            rawKeys.removeLast()
            escapedToRaw = true
            lastTransform = .none
            displayedText = String(rawKeys)
            return Self.computeDiffAction(old: oldDisplayed, new: displayedText, typedChar: ch)
        }
        let keysBeforeUndo = rawKeys
        var undoesTone = false
        if case .tone = lastTransform { undoesTone = true }
        if !consumedAsTransform, handleUndoIfApplicable(ch: ch, lower: lower, isUpper: isUpper) {
            rawKeys = Array(renderSlotsLiterally())
            if undoesTone, autoRestoreEnglish {
                keysWithDoubledTone = keysBeforeUndo
            }
            let newDisplayed = textAfterToneUndo
            displayedText = newDisplayed
            return Self.computeDiffAction(old: oldDisplayed, new: newDisplayed, typedChar: ch)
        }

        // 2. 'd' -> 'đ' (consecutive 'dd')
        if lower == "d", let lastIdx = slots.indices.last,
           slots[lastIdx].base == "d", slots[lastIdx].modifier == .none {
            slots[lastIdx].modifier = .stroke
            lastTransform = .stroke(slotIndex: lastIdx, triggerKey: ch)
            consumedAsTransform = true
        }

        // 2b. A later 'd' strokes the first one: "dod" -> "đo", "dungd" -> "đung" (no Vietnamese syllable ends in 'd')
        if !consumedAsTransform, lower == "d", canStrokeLeadingD {
            slots[0].modifier = .stroke
            lastTransform = .stroke(slotIndex: 0, triggerKey: ch)
            consumedAsTransform = true
        }

        // 3. Circumflex: 'aa' -> 'â', 'ee' -> 'ê', 'oo' -> 'ô'
        if !consumedAsTransform, (lower == "a" || lower == "e" || lower == "o") {
            if let targetIdx = findCircumflexTarget(for: lower) {
                slots[targetIdx].modifier = .circumflex
                lastTransform = .circumflex(slotIndex: targetIdx, triggerKey: ch)
                consumedAsTransform = true
            }
        }

        // 4. Horn / Breve: 'w'
        if !consumedAsTransform, lower == "w" {
            let snapshotBefore = slots
            if applyHornOrBreveW(isUpper: isUpper) {
                lastTransform = .hornBreve(previousSlots: snapshotBefore, triggerKey: ch)
                consumedAsTransform = true
            }
        }

        // 5. Tone marks: s, f, r, x, j, z (only when word already has at least one vowel)
        if !consumedAsTransform, hasAnyVowelSlot {
            if let mappedTone = Self.toneForKey(lower) {
                if tone != mappedTone {
                    tone = mappedTone
                    lastTransform = .tone(mappedTone, triggerKey: ch)
                    consumedAsTransform = true
                }
            } else if lower == "z", tone != .none {
                tone = .none
                lastTransform = .tone(.none, triggerKey: ch)
                consumedAsTransform = true
            }
        }

        // 6. Normal letter append if not consumed as a modifier/tone
        if !consumedAsTransform {
            // Only stretch syllables that are already accented, so English doubles ("mutt" + "s") stay untouched.
            if hasAccent, let last = slots.last, last.base == lower, last.modifier == .none {
                appendStretchedSlot(lower, isUpper: isUpper)
                isAmbiguousStretch = stretchCount == 1 && !isDeliberateStretch(of: lower)
            } else {
                stretchCount = 0
                slots.append(LetterSlot(base: lower, isUppercase: isUpper, modifier: .none))
            }
            // Re-check deferred 'u' + 'o' horn normalization when 'o' or coda completes 'ươ' (e.g. "thuowng" -> 'ư'+'o' -> "thương")
            normalizeCompoundHornIfNeeded()
            lastTransform = .none
        }

        // A stretched tail ends the word: anything but more of the same letter (or a first tone mark) means
        // it was never a stretch ("vision", "wanna", "rosette").
        let brokeStretch = previousStretch > 0 && stretchCount <= previousStretch
            && (previousTone != .none || tone == previousTone)

        let newDisplayed: String
        if isAmbiguousStretch && autoRestoreEnglish {
            // Show the raw keys for now; one more repeat ("gifi" -> "gifii") confirms the stretch.
            newDisplayed = String(rawKeys)
        } else if autoRestoreEnglish && !brokeStretch && isAwaitingVowelMark {
            // "hues" may still become "huế", so keep listening; show the plain keys in case it is English
            lastTransform = .none
            newDisplayed = tone == .none ? renderSlotsLiterally() : String(rawKeys)
        } else if hasAnyTransformApplied && autoRestoreEnglish && (brokeStretch || !isValidVietnameseStructure()) {
            escapedToRaw = true
            lastTransform = .none
            newDisplayed = String(rawKeys)
        } else {
            newDisplayed = renderTargetWord()
        }
        displayedText = newDisplayed
        return Self.computeDiffAction(old: oldDisplayed, new: newDisplayed, typedChar: ch)
    }

    /// Expands the word before `boundary` if it is one of the user's abbreviations.
    /// The replacement excludes the boundary character itself, which the caller still has to deliver.
    public mutating func expandShortcut(before boundary: Character) -> TelexKeyAction? {
        guard !shortcuts.isEmpty, !displayedText.isEmpty, !continuesEarlierText,
              !Self.joinsWords(boundary), !"[]{}".contains(boundary) else { return nil } // brackets type "ư" and "ơ"
        // "us" shows as "ú" in Telex, so also look up the keys that were actually pressed
        let typed = String(rawKeys)
        guard let expansion = shortcuts[displayedText.lowercased()] ?? shortcuts[typed.lowercased()] else { return nil }
        let action = TelexKeyAction.replace(
            backspaces: displayedText.count,
            replacement: TextShortcut.matchCase(of: typed, in: expansion)
        )
        reset()
        return action
    }

    /// Characters that glue words together in addresses, numbers and identifiers.
    private static func joinsWords(_ ch: Character) -> Bool {
        ch.isNumber || "@#_-/\\&=+%$~".contains(ch)
    }

    /// Convenience helper for batch-testing whole strings (spaces reset word boundaries).
    public mutating func processSequence(_ text: String) -> String {
        var screen = ""
        for ch in text {
            if ch == "\u{8}" { // backspace in test string
                _ = processBackspace()
                if !screen.isEmpty { screen.removeLast() }
                continue
            }
            if !ch.isLetter, case .replace(let backspaces, let replacement)? = expandShortcut(before: ch) {
                screen.removeLast(min(backspaces, screen.count))
                screen.append(contentsOf: replacement)
            }
            let action = processKey(ch)
            switch action {
            case .passThrough:
                screen.append(ch)
            case .replace(let backspaces, let replacement):
                if backspaces > 0 {
                    let dropCount = min(backspaces, screen.count)
                    screen.removeLast(dropCount)
                }
                screen.append(contentsOf: replacement)
            }
        }
        return screen
    }

    // MARK: - Bracket Shortcuts ('[' -> 'ư', ']' -> 'ơ')

    private mutating func processBracketKey(_ ch: Character) -> TelexKeyAction {
        let oldDisplayed = displayedText

        // Double bracket '[[' -> '[', ']]' -> ']'
        if case .bracketVowel(let prevBracket) = lastTransform, prevBracket == ch, !slots.isEmpty {
            slots.removeLast()
            rawKeys.removeLast()
            reset()
            // Replace the previously inserted 'ư'/'ơ' with the literal bracket
            return .replace(backspaces: 1, replacement: String(ch))
        }

        if escapedToRaw {
            reset()
            return .passThrough
        }

        let isUpper = (ch == "{" || ch == "}")
        let base: Character = (ch == "[" || ch == "{") ? "u" : "o"
        rawKeys.append(ch)
        stretchCount = 0
        slots.append(LetterSlot(base: base, isUppercase: isUpper, modifier: .horn))
        normalizeCompoundHornIfNeeded()
        lastTransform = .bracketVowel(rawBracket: ch)

        let newDisplayed: String
        if hasAnyTransformApplied && autoRestoreEnglish && !isValidVietnameseStructure() {
            escapedToRaw = true
            lastTransform = .none
            newDisplayed = String(rawKeys)
        } else {
            newDisplayed = renderTargetWord()
        }
        displayedText = newDisplayed
        return Self.computeDiffAction(old: oldDisplayed, new: newDisplayed, typedChar: ch)
    }

    // MARK: - Double-Tap Undo Logic

    private mutating func handleUndoIfApplicable(ch: Character, lower: Character, isUpper: Bool) -> Bool {
        switch lastTransform {
        case .none, .bracketVowel:
            return false

        case .tone(let prevTone, _):
            if let keyTone = Self.toneForKey(lower), keyTone == prevTone, prevTone != .none {
                tone = .none
                slots.append(LetterSlot(base: lower, isUppercase: isUpper, modifier: .none))
                escapedToRaw = true
                lastTransform = .none
                return true
            }
            if lower == "z", prevTone == .none {
                slots.append(LetterSlot(base: lower, isUppercase: isUpper, modifier: .none))
                escapedToRaw = true
                lastTransform = .none
                return true
            }
            return false

        case .circumflex(let idx, _):
            if idx < slots.count, slots[idx].base == lower {
                slots[idx].modifier = .none
                slots.append(LetterSlot(base: lower, isUppercase: isUpper, modifier: .none))
                escapedToRaw = true
                lastTransform = .none
                return true
            }
            return false

        case .stroke(let idx, _):
            if lower == "d", idx < slots.count {
                slots[idx].modifier = .none
                slots.append(LetterSlot(base: lower, isUppercase: isUpper, modifier: .none))
                escapedToRaw = true
                lastTransform = .none
                return true
            }
            return false

        case .hornBreve(let prevSlots, _):
            if lower == "w" {
                slots = prevSlots
                slots.append(LetterSlot(base: lower, isUppercase: isUpper, modifier: .none))
                escapedToRaw = true
                lastTransform = .none
                return true
            }
            return false
        }
    }

    // MARK: - Stretched Endings

    private mutating func appendStretchedSlot(_ base: Character, isUpper: Bool) {
        slots.append(LetterSlot(base: base, isUppercase: isUpper, modifier: .none))
        stretchCount += 1
        lastTransform = .none
    }

    /// Whether a single repeated letter is already convincing, or could still be English ("guru", "retest", "watt").
    private func isDeliberateStretch(of letter: Character) -> Bool {
        let keys = rawKeys.map { Character($0.lowercased()) }
        if keys.first == "w" { return false }
        if keys.dropLast().last == letter { return true }
        if keys.contains(where: { $0 == "w" || $0 == "[" || $0 == "]" || !$0.isASCII }) { return true }
        return zip(keys, keys.dropFirst()).contains { $0 == $1 && "aeod".contains($0) }
    }

    // MARK: - Telex Modifier Rules

    private var hasAnyVowelSlot: Bool {
        slots.contains { Self.isVowelBase($0.base) }
    }

    private var canStrokeLeadingD: Bool {
        guard slots.count >= 2, slots[0].base == "d", slots[0].modifier == .none else { return false }
        var stroked = self
        stroked.slots[0].modifier = .stroke
        return stroked.isValidVietnameseStructure()
    }

    private func findCircumflexTarget(for base: Character) -> Int? {
        let onsetLen = onsetLength(in: slots)
        guard onsetLen < slots.count else { return nil }
        // Search backwards within the active syllable nucleus for an unmodified matching base vowel
        for idx in stride(from: slots.count - 1, through: onsetLen, by: -1) {
            if slots[idx].base == base && slots[idx].modifier == .none {
                // Do not jump across a vowel that cannot follow the marked one: "ngoeo", "ngoao" (but "toio" -> "tôi")
                if idx + 1 < slots.count, Self.isVowelBase(slots[idx + 1].base),
                   !Self.circumflexDiphthongs.contains("\(base)\(slots[idx + 1].base)") {
                    return nil
                }
                return idx
            }
        }
        return nil
    }

    private mutating func applyHornOrBreveW(isUpper: Bool) -> Bool {
        // Standalone initial 'w' -> 'ư'
        if slots.isEmpty {
            slots.append(LetterSlot(base: "u", isUppercase: isUpper, modifier: .horn))
            return true
        }

        let onsetLen = onsetLength(in: slots)
        guard onsetLen < slots.count else {
            return false
        }

        let nucleusIndices = Array(onsetLen..<slots.count).filter { Self.isVowelBase(slots[$0].base) }
        guard !nucleusIndices.isEmpty else {
            return false
        }

        // Case 1: 'uo' in nucleus (e.g. "uow", "thuowng", "thuongw", "huowu", "nuocw") -> 'ươ'
        for pos in 0..<(nucleusIndices.count - 1) {
            let i1 = nucleusIndices[pos]
            let i2 = nucleusIndices[pos + 1]
            if i2 == i1 + 1, slots[i1].base == "u", slots[i2].base == "o" {
                if slots[i1].modifier != .horn || slots[i2].modifier != .horn {
                    // Exception: open "thuo" + w = "thuở" ('u' stays 'u', 'o' becomes 'ơ') ONLY when onset is "th" and no coda;
                    // for general Telex ("muow", "tuow", "uow", "thuongw"), "ươ" is standard (and if coda follows, normalize handles it).
                    let isOpenThuo = i2 == slots.count - 1
                        && slots[0..<onsetLen].map(\.base) == ["t", "h"]
                        && slots[i1].modifier == .none
                        && slots[i2].modifier == .none
                    if isOpenThuo {
                        slots[i2].modifier = .horn
                        return true
                    }
                    slots[i1].modifier = .horn
                    slots[i2].modifier = .horn
                    return true
                }
            }
        }

        // Case 2: 'ua' in nucleus (onset already excludes 'qu', so "muaw" -> "mưa", whereas "quaw" has nucleus ['a'] -> "quă")
        for pos in 0..<(nucleusIndices.count - 1) {
            let i1 = nucleusIndices[pos]
            let i2 = nucleusIndices[pos + 1]
            if i2 == i1 + 1, slots[i1].base == "u", slots[i2].base == "a" {
                if slots[i1].modifier != .horn {
                    slots[i1].modifier = .horn
                    return true
                }
            }
        }

        // "uu" -> "ưu" ("luuwj" -> "lựu")
        for (i1, i2) in zip(nucleusIndices, nucleusIndices.dropFirst())
        where i2 == i1 + 1 && slots[i1].base == "u" && slots[i2].base == "u"
            && slots[i1].modifier == .none && slots[i2].modifier == .none {
            slots[i1].modifier = .horn
            return true
        }

        // Case 3: Modify the most recent eligible vowel ('a' -> 'ă', 'o' -> 'ơ', 'u' -> 'ư')
        for idx in nucleusIndices.reversed() {
            switch slots[idx].base {
            case "a":
                if slots[idx].modifier != .breve {
                    slots[idx].modifier = .breve
                    return true
                }
            case "o":
                if slots[idx].modifier != .horn {
                    slots[idx].modifier = .horn
                    return true
                }
            case "u":
                if slots[idx].modifier != .horn {
                    slots[idx].modifier = .horn
                    return true
                }
            default:
                continue
            }
        }

        return false
    }

    /// Handles typing `t-h-u-w-o-n-g` (where `w` was typed right after `u` making `ưo`, followed by `n`/`c`/`t`/`p`/`m`/`i`/`u`),
    /// upgrading `ưo` + coda/glide into `ươ` (`thương`, `nước`, `mười`, `hươu`).
    /// Likewise upgrades open `uơ` (`thuở`) once a coda/glide follows (`thuowng` → `thương`).
    private mutating func normalizeCompoundHornIfNeeded() {
        let onsetLen = onsetLength(in: slots)
        guard onsetLen + 2 <= slots.count else { return }

        for i in onsetLen..<(slots.count - 1) {
            if slots[i].base == "u", slots[i].modifier == .none,
               slots[i + 1].base == "o", slots[i + 1].modifier == .horn,
               (i + 2) < slots.count {
                slots[i].modifier = .horn
            }
            if slots[i].base == "u", slots[i].modifier == .horn,
               slots[i + 1].base == "o", slots[i + 1].modifier == .none {
                // If followed by any coda or trailing 'i'/'u' ("ưon", "ưoc", "ưoi", "ưou"), 'ưo' in Vietnamese is ALWAYS 'ươ'!
                let hasTrailing = (i + 2) < slots.count
                if hasTrailing {
                    slots[i + 1].modifier = .horn
                }
            }
        }
    }

    // MARK: - Syllable Structure, English Validator & Rendering

    private func onsetLength(in items: [LetterSlot]) -> Int {
        guard !items.isEmpty else { return 0 }

        // 'qu' + another vowel -> onset is 2 ("qu")
        if items.count >= 3,
           items[0].base == "q", items[1].base == "u", items[1].modifier == .none,
           Self.isVowelBase(items[2].base) {
            return 2
        }

        // 'gi' + another vowel -> onset is 2 ("gi"); otherwise 'g' is onset and 'i' is nucleus ("gì", "gìn")
        if items.count >= 3,
           items[0].base == "g", items[0].modifier == .none,
           items[1].base == "i", items[1].modifier == .none,
           Self.isVowelBase(items[2].base) {
            return 2
        }

        var count = 0
        while count < items.count && !Self.isVowelBase(items[count].base) {
            count += 1
        }
        return count
    }

    private var hasAccent: Bool {
        tone != .none || slots.contains { $0.modifier != .none }
    }

    /// The syllable without its stretched tail; this is what spelling and tone rules apply to.
    private var coreSlots: [LetterSlot] {
        Array(slots.dropLast(stretchCount))
    }

    private var hasAnyTransformApplied: Bool {
        if tone != .none { return true }
        if rawKeys.contains(where: { $0 == "[" || $0 == "]" || $0 == "{" || $0 == "}" }) { return true }
        return slots.contains { $0.modifier != .none } || slots.count != rawKeys.count
    }

    /// "ue" and "uu" only exist as "uê" and "ưu", so a tone or "đ" typed first has to wait for the vowel mark.
    private var isAwaitingVowelMark: Bool {
        guard tone != .none || slots.first?.modifier == .stroke, stretchCount == 0 else { return false }
        let onsetLen = onsetLength(in: slots)
        let nucleus = slots.dropFirst(onsetLen).prefix { Self.isVowelBase($0.base) }
        guard nucleus.count == 2, nucleus.allSatisfy({ $0.modifier == .none }), nucleus.first?.base == "u",
              let last = nucleus.last?.base, last == "e" || last == "u" else { return false }
        var marked = self
        marked.slots[last == "e" ? onsetLen + 1 : onsetLen].modifier = last == "e" ? .circumflex : .horn
        return marked.isValidVietnameseStructure()
    }

    /// The word after a double letter removed its tone: "tesst" -> "test", but "password" keeps both letters.
    private var textAfterToneUndo: String {
        let single = String(rawKeys)
        guard let keys = keysWithDoubledTone, !Self.englishSingles.contains(single.lowercased()) else { return single }
        let doubled = String(keys)
        return Self.isEnglishWithDoubleLetter(doubled.lowercased()) ? doubled : single
    }

    private func isValidVietnameseStructure() -> Bool {
        let slots = coreSlots
        guard !slots.isEmpty else { return true }

        let onsetLen = onsetLength(in: slots)
        let onsetStr = slots[0..<onsetLen].map { slot -> String in
            slot.modifier == .stroke ? "đ" : String(slot.base)
        }.joined()

        // Allow standalone "đ" / "đc" abbreviation when no vowels are typed yet
        if onsetLen == slots.count {
            if slots.contains(where: { $0.modifier == .stroke }) {
                return onsetStr == "đ" || onsetStr == "đc"
            }
            return Self.validOnsets.contains(onsetStr)
        }

        guard Self.validOnsets.contains(onsetStr) else {
            return false
        }

        // Extract contiguous vowel cluster
        var vowelEnd = onsetLen
        while vowelEnd < slots.count && Self.isVowelBase(slots[vowelEnd].base) {
            vowelEnd += 1
        }
        let vowelCount = vowelEnd - onsetLen
        guard vowelCount >= 1 && vowelCount <= 3 else {
            return false
        }

        // Remaining slots MUST be a purely consonantal Vietnamese coda (no second vowel cluster!)
        let codaSlots = slots[vowelEnd..<slots.count]
        if codaSlots.contains(where: { Self.isVowelBase($0.base) || $0.modifier != .none }) {
            return false
        }

        let codaStr = codaSlots.map { String($0.base) }.joined()
        // Central Highlands place names ("Đắk Lắk", "Krông Pắk") are the only syllables ending in 'k'.
        // Kept to 'ă' after đ/l/p so English words ("task", "book", "hawk", "awk") are still restored.
        let isHighlandsAk = codaStr == "k"
            && vowelCount == 1
            && slots[onsetLen].modifier == .breve
            && Self.highlandsAkOnsets.contains(onsetStr)
        guard isHighlandsAk || Self.validCodas.contains(codaStr) else {
            return false
        }

        if onsetStr == "z", Self.englishZWords.contains(String(rawKeys).lowercased()) {
            return false
        }
        if onsetStr == "đ", Self.englishDWords.contains(String(rawKeys).lowercased()) {
            return false
        }

        // Reject standalone initial 'w' -> 'ư' followed by invalid English patterns like "with" (ưith -> already caught by coda 'th'),
        // or "web" (coda 'b'), "word" (coda 'rd'), "win" -> 'ưin' ('ưi' + 'n' does not exist in Vietnamese!)
        let vowelPattern = slots[onsetLen..<vowelEnd].map { slot -> String in
            Self.renderChar(base: slot.base, isUppercase: false, modifier: slot.modifier, tone: .none)
        }.joined()

        if Self.impossibleVowelClusters.contains(vowelPattern) {
            return false
        }
        if vowelCount == 3, !Self.vowelTriples.contains(String(slots[onsetLen..<vowelEnd].map(\.base))) {
            return false
        }
        if !codaStr.isEmpty && vowelCount >= 2 {
            // Nothing follows a glide: rejects "win" (ưin), "music" (muíc), "pains" (páin), "trauma" (trâum)
            let last = slots[vowelEnd - 1].base
            let previous = slots[vowelEnd - 2].base
            if last == "i" || last == "u" || (last == "y" && previous != "u")
                || (last == "o" && (previous == "a" || previous == "e")) {
                return false
            }
        }

        return true
    }

    private func renderSlotsLiterally() -> String {
        var out = ""
        out.reserveCapacity(slots.count)
        for slot in slots {
            out.append(Self.renderChar(
                base: slot.base,
                isUppercase: slot.isUppercase,
                modifier: slot.modifier,
                tone: .none
            ))
        }
        return out
    }

    private func renderTargetWord() -> String {
        guard hasAnyTransformApplied else {
            return String(rawKeys)
        }

        if autoRestoreEnglish && !isValidVietnameseStructure() {
            return String(rawKeys)
        }

        let toneIdx = computeToneSlotIndex()
        var out = ""
        out.reserveCapacity(slots.count)
        for (idx, slot) in slots.enumerated() {
            let appliedTone: Tone = (idx == toneIdx) ? tone : .none
            out.append(Self.renderChar(
                base: slot.base,
                isUppercase: slot.isUppercase,
                modifier: slot.modifier,
                tone: appliedTone
            ))
        }
        return out
    }

    private func computeToneSlotIndex() -> Int? {
        guard tone != .none else { return nil }
        let slots = coreSlots
        let onsetLen = onsetLength(in: slots)
        guard onsetLen < slots.count else { return nil }

        var vowelIndices: [Int] = []
        for idx in onsetLen..<slots.count {
            if Self.isVowelBase(slots[idx].base) {
                vowelIndices.append(idx)
            } else {
                break
            }
        }
        guard !vowelIndices.isEmpty else { return nil }

        if vowelIndices.count == 1 {
            return vowelIndices[0]
        }

        let hasCoda = (vowelIndices.last! + 1) < slots.count

        // 1. Compound 'ươ' -> tone goes on 'ơ'
        for pos in 0..<(vowelIndices.count - 1) {
            let i1 = vowelIndices[pos]
            let i2 = vowelIndices[pos + 1]
            if slots[i1].base == "u", slots[i1].modifier == .horn,
               slots[i2].base == "o", slots[i2].modifier == .horn {
                return i2
            }
        }

        // 2. Any other modified vowel (ă, â, ê, ô, ơ, ư) takes the tone
        if let modIdx = vowelIndices.first(where: { slots[$0].modifier != .none }) {
            return modIdx
        }

        // 3. Two unmodified vowels
        if vowelIndices.count == 2 {
            if hasCoda {
                return vowelIndices[1]
            }
            let pair = "\(slots[vowelIndices[0]].base)\(slots[vowelIndices[1]].base)"
            if pair == "oa" || pair == "oe" || pair == "uy" {
                return modernTonePlacement ? vowelIndices[1] : vowelIndices[0]
            }
            return vowelIndices[0]
        }

        // 4. Three unmodified vowels (oai, oay, uay, khuya, khuỷu...) -> middle vowel
        return vowelIndices[1]
    }

    // MARK: - Minimal Diff & Backspace Reconstruction

    private static func computeDiffAction(old: String, new: String, typedChar: Character) -> TelexKeyAction {
        if new == old + String(typedChar) {
            return .passThrough
        }

        let oldChars = Array(old)
        let newChars = Array(new)
        var common = 0
        let limit = min(oldChars.count, newChars.count)
        while common < limit && oldChars[common] == newChars[common] {
            common += 1
        }

        let backspaces = oldChars.count - common
        let replacement = String(newChars[common..<newChars.count])
        return .replace(backspaces: backspaces, replacement: replacement)
    }

    private mutating func rebuildFromDisplayed(_ text: String) {
        var newSlots: [LetterSlot] = []
        var detectedTone: Tone = .none

        for ch in text {
            if let decomposed = Self.decomposeMap[ch] {
                newSlots.append(LetterSlot(
                    base: decomposed.base,
                    isUppercase: decomposed.isUpper,
                    modifier: decomposed.modifier
                ))
                if decomposed.tone != .none {
                    detectedTone = decomposed.tone
                }
            } else if ch.isASCII && ch.isLetter {
                newSlots.append(LetterSlot(
                    base: Character(ch.lowercased()),
                    isUppercase: ch.isUppercase,
                    modifier: .none
                ))
            }
        }

        self.slots = newSlots
        self.tone = detectedTone
        self.stretchCount = 0
        if hasAccent, let last = newSlots.last, last.modifier == .none {
            let run = newSlots.reversed().prefix { $0.base == last.base && $0.modifier == .none }.count
            self.stretchCount = run - 1
        }
        self.rawKeys = Array(text)
        self.escapedToRaw = false
        self.keysBeforeStrokeUndo = nil
        self.keysWithDoubledTone = nil
        self.lastTransform = .none
        self.displayedText = text
    }

    // MARK: - Static Linguistic & Unicode Tables

    private static func isVowelBase(_ c: Character) -> Bool {
        c == "a" || c == "e" || c == "i" || c == "o" || c == "u" || c == "y"
    }

    private static func toneForKey(_ lower: Character) -> Tone? {
        switch lower {
        case "s": return .acute
        case "f": return .grave
        case "r": return .hook
        case "x": return .tilde
        case "j": return .dot
        default: return nil
        }
    }

    private static let validOnsets: Set<String> = [
        "", "b", "c", "ch", "d", "đ", "g", "gh", "gi", "h",
        "k", "kh", "l", "m", "n", "ng", "ngh", "nh", "p", "ph",
        "q", "qu", "r", "s", "t", "th", "tr", "v", "x",
        // Informal chat spelling ("zậy", "zui", "dzô")
        "z", "dz"
    ]

    private static let validCodas: Set<String> = [
        "", "c", "ch", "m", "n", "ng", "nh", "p", "t"
    ]

    /// Everyday English words that would otherwise read as chat spelling with a 'z' onset.
    private static let englishZWords: Set<String> = ["zoom", "zero", "zest", "zips"]

    /// Beginnings of everyday English words that a later 'd' would otherwise turn into "đ" ("died", "defend", "deduce").
    private static let englishDWords: Set<String> = [
        "died", "dyed", "dosed", "diod", "defend", "deduc", "deformed", "daydre", "disdai", "dude"
    ]
    /// "didn't" and "dad's"
    private static let englishBeforeApostrophe: Set<String> = ["didn", "dad"]

    private static let highlandsAkOnsets: Set<String> = ["đ", "l", "p"]

    private static let impossibleVowelClusters: Set<String> = [
        "ưe", "ưê", "ơe", "ơê", "ơiư", "ưoư", "aa", "ee", "ii", "uu", "yy", "ăi", "ău", "ăy",
        "ae", "ea", "ei", "ou", "ue", "ya", "yi", "yo", "yu",
        // "very", "before", "away"
        "ey", "êy", "êo", "ăa"
    ]

    /// The only three-vowel spellings, ignoring marks: rejects "year" (yẻa), "nursery" (nuẻy), "your" (yỏu).
    private static let vowelTriples: Set<String> = [
        "ieu", "yeu", "oai", "oay", "oao", "oeo", "uay", "uoi", "uou", "uya", "uye", "uyu"
    ]

    /// Vowels that may follow a circumflexed one: "âu", "ây", "êu", "ôi".
    private static let circumflexDiphthongs: Set<String> = ["au", "ay", "eu", "oi"]

    private static func isEnglishWithDoubleLetter(_ keys: String) -> Bool {
        if englishDoublePrefixes.contains(keys) { return true }
        // Longer entries also cover their endings: "issue" -> "issues", "password" -> "passwords"
        // (but "trusst" and "chesst" are "trust" and "chest", not "truss" and "chess")
        return keys.count > 5 && (5..<keys.count).contains { length in
            let start = String(keys.prefix(length))
            return englishDoubles.contains(start) && !(length == 5 && start.hasSuffix("ss"))
        }
    }

    /// Everyday English words (or their beginnings) with a double "s", "f" or "r" that Telex would reduce to one.
    /// Entries shorter than five letters match exactly, so "passt" still gives "past".
    private static let englishDoubles: Set<String> = Set("""
        pass passed passes passing passenger passage passion passive passport password passcode passphrase \
        miss missed misses missing mission missile mississippi boss bosses loss losses less lesser lesson \
        mess messed messes messy message messaging messenger messi kiss kissed kisses kissing toss tossed tossing \
        moss fuss fussy bass bassist mass masses massive massage massacre sass chess chassis \
        possess possible possibl possibility issue tissue \
        asset assign assist associat assum assur assembl assert assess assault assassin \
        essay essen session vessel dessert necess excess express russia hassle gossip cassette cassava lasso tassel \
        recess harass hussein hussar nissan \
        diff differ difficult diffus buff buffer buffet buffalo cuff huff puff puffy riff tiff \
        office offici offer offend offens offline offset offshore offspring offload offbeat \
        effect effici effort affair affect afford affili affirm affin suffer suffici suffix suffoc \
        coffee coffin toffee muffin raffle baffle ruffle waffle paraffin tariff traffic giraffe \
        err errand error erratic array arrang arrest arriv arrow arrog arrears \
        carry carriage carried carrier carries carrot current currenc curricul curry correct correl corresp corridor corrupt corros \
        hurry hurried hurries hurricane horrib horrif horror borrow barrel barrier barry berry berries cherry cherries \
        marry marriage married marries merry mirror narrow narrat sorry sorrow surround surrend surrog surreal lorry \
        terribl terrif territor terror terrac terrain terry tomorrow torrent parrot perry harry larry \
        affix afflict afflue affront affair assail assay assent assort assuag barrack barrage barren \
        baffling bassoon buffoon burrow burrito caffein cesspool chauffeur chiffon coffer corrod \
        currant cirrus essence cassius bossy bossi buffed buffing barrett \
        darren derrick diarrhea disarray dissatisf dissect dissent dissert disservice dissolv dossier \
        effluen effus essex gauss guerrilla harris herring hessian hurrah kerry lasses lessen massif missouri \
        misspell mussel offhand offs ossif passover pierre pissed porridge purr pussy raffia ross ruffian russell \
        saffron sassy serrated sierra suffrage surrey sussex terrier torrid truss turret tussle vassal warren \
        worry worried worries worrying warran warrior quarrel quarry garrison irregular irrelevan irrigat irrita referr deferr
        """.split(separator: " ").map(String.init))

    private static let englishDoublePrefixes: Set<String> = Set(englishDoubles.flatMap { word in
        (1...word.count).map { String(word.prefix($0)) }
    })

    /// Everyday words typed with a double letter on purpose to drop the tone ("hass" -> "has", "arre" -> "are").
    private static let englishSingles: Set<String> = Set("""
        as is us of his has this gas bus yes or nor car bar far her per tar are sure cure bare care case base \
        mas mar ter cor par core lose pose dose tore ware
        """.split(separator: " ").map(String.init))

    // Every precomposed Vietnamese vowel & 'đ' in NFC Unicode: [tone: 0..5] = [none, acute, grave, hook, tilde, dot]
    private static let vowelTable: [String: [Character]] = [
        "a_none":       ["a", "á", "à", "ả", "ã", "ạ"],
        "A_none":       ["A", "Á", "À", "Ả", "Ã", "Ạ"],
        "a_circumflex": ["â", "ấ", "ầ", "ẩ", "ẫ", "ậ"],
        "A_circumflex": ["A\u{0302}", "Ấ", "Ầ", "Ẩ", "Ẫ", "Ậ"].map { Character($0.precomposedStringWithCanonicalMapping) },
        "a_breve":      ["ă", "ắ", "ằ", "ẳ", "ẵ", "ặ"],
        "A_breve":      ["Ă", "Ắ", "Ằ", "Ẳ", "Ẵ", "Ặ"],
        "e_none":       ["e", "é", "è", "ẻ", "ẽ", "ẹ"],
        "E_none":       ["E", "É", "È", "Ẻ", "Ẽ", "Ẹ"],
        "e_circumflex": ["ê", "ế", "ề", "ể", "ễ", "ệ"],
        "E_circumflex": ["Ê", "Ế", "Ề", "Ể", "Ễ", "Ệ"],
        "i_none":       ["i", "í", "ì", "ỉ", "ĩ", "ị"],
        "I_none":       ["I", "Í", "Ì", "Ỉ", "Ĩ", "Ị"],
        "o_none":       ["o", "ó", "ò", "ỏ", "õ", "ọ"],
        "O_none":       ["O", "Ó", "Ò", "Ỏ", "Õ", "Ọ"],
        "o_circumflex": ["ô", "ố", "ồ", "ổ", "ỗ", "ộ"],
        "O_circumflex": ["Ô", "Ố", "Ồ", "Ổ", "Ỗ", "Ộ"],
        "o_horn":       ["ơ", "ớ", "ờ", "ở", "ỡ", "ợ"],
        "O_horn":       ["Ơ", "Ớ", "Ờ", "Ở", "Ỡ", "Ợ"],
        "u_none":       ["u", "ú", "ù", "ủ", "ũ", "ụ"],
        "U_none":       ["U", "Ú", "Ù", "Ủ", "Ũ", "Ụ"],
        "u_horn":       ["ư", "ứ", "ừ", "ử", "ữ", "ự"],
        "U_horn":       ["Ư", "Ứ", "Ừ", "Ử", "Ữ", "Ự"],
        "y_none":       ["y", "ý", "ỳ", "ỷ", "ỹ", "ỵ"],
        "Y_none":       ["Y", "Ý", "Ỳ", "Ỷ", "Ỹ", "Ỵ"]
    ]

    private static func renderChar(
        base: Character,
        isUppercase: Bool,
        modifier: CharModifier,
        tone: Tone
    ) -> String {
        if base == "d" && modifier == .stroke {
            return isUppercase ? "Đ" : "đ"
        }
        let prefix = isUppercase ? base.uppercased() : String(base)
        let modKey: String
        switch modifier {
        case .none: modKey = "none"
        case .circumflex: modKey = "circumflex"
        case .breve: modKey = "breve"
        case .horn: modKey = "horn"
        case .stroke: modKey = "none"
        }
        if let row = vowelTable["\(prefix)_\(modKey)"] {
            return String(row[tone.rawValue])
        }
        return prefix
    }

    private struct DecomposedChar: Sendable {
        let base: Character
        let isUpper: Bool
        let modifier: CharModifier
        let tone: Tone
    }

    private static let decomposeMap: [Character: DecomposedChar] = {
        var map: [Character: DecomposedChar] = [
            "đ": DecomposedChar(base: "d", isUpper: false, modifier: .stroke, tone: .none),
            "Đ": DecomposedChar(base: "d", isUpper: true, modifier: .stroke, tone: .none)
        ]
        let bases: [(Character, [CharModifier])] = [
            ("a", [.none, .circumflex, .breve]),
            ("e", [.none, .circumflex]),
            ("i", [.none]),
            ("o", [.none, .circumflex, .horn]),
            ("u", [.none, .horn]),
            ("y", [.none])
        ]
        for (base, mods) in bases {
            for isUpper in [false, true] {
                for mod in mods {
                    for tone in Tone.allCases {
                        let rendered = renderChar(base: base, isUppercase: isUpper, modifier: mod, tone: tone)
                        if let ch = rendered.first {
                            map[ch] = DecomposedChar(base: base, isUpper: isUpper, modifier: mod, tone: tone)
                        }
                    }
                }
            }
        }
        return map
    }()
}
