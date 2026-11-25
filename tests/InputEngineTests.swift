import Foundation

struct Session {
    var engine: InputEngine
    var output = ""
    var marked = ""
    var beeps = 0
    var hints: [String] = []
    var modeHints: [String] = []

    init(pinyinLookup: @escaping (String) -> [String] = { _ in [] },
         wubiCandidates: ((String) -> [InputCandidate])? = nil,
         pinyinCandidates: ((String) -> [InputCandidate])? = nil) {
        let words = ["q": ["我", "金"], "imde": ["没有"],
                     "a": (1...12).map { "候选\($0)" }]
        engine = InputEngine(lookup: { words[$0] ?? [] }, pinyinLookup: pinyinLookup,
                             wubiCandidates: wubiCandidates, pinyinCandidates: pinyinCandidates)
    }

    @discardableResult
    mutating func key(_ text: String = "", code: UInt16 = 0,
                      capsLock: Bool = false, shortcut: Bool = false) -> InputResult {
        let result = engine.handle(InputKey(text: text, code: code, capsLock: capsLock, shortcut: shortcut))
        apply(result.effects)
        // Like the client app, process events declined by the input method.
        if !result.handled && !shortcut {
            if code == 51 { if !output.isEmpty { output.removeLast() } }
            else if code == 36 || code == 76 { output += "\n" }
            else if code == 48 { output += "\t" }
            else if code == 0 || code == 49 { output += text }
        }
        return result
    }

    mutating func type(_ text: String) {
        for character in text { key(String(character)) }
    }

    mutating func apply(_ effects: [InputEffect]) {
        for effect in effects {
            switch effect {
            case .insert(let text): output += text; marked = ""
            case .queryExternal, .queryUnicode, .savePhrase: break
            case .refresh: marked = engine.markedText
            case .quoteHint(let text): hints.append(text)
            case .modeHint(let text): modeHints.append(text)
            case .beep: beeps += 1
            }
        }
    }

    mutating func deactivate() {
        let effects = engine.deactivate()
        apply(effects)
    }

    mutating func modifiers(code: UInt16 = 56, leftDown: Bool, rightDown: Bool = false, shortcut: Bool = false, other: Bool = false) {
        let result = engine.handle(InputKey(code: code, shortcut: shortcut,
            isModifierChange: true, leftShiftDown: leftDown, rightShiftDown: rightDown, otherModifier: other))
        apply(result.effects)
    }

    mutating func tapLeftShift() {
        modifiers(leftDown: true)
        modifiers(leftDown: false)
    }

    mutating func tapRightShift() {
        modifiers(code: 60, leftDown: false, rightDown: true)
        modifiers(code: 60, leftDown: false)
    }
}

func runInputEngineTests() {
    var decimal = Session()
    decimal.type("3.14")
    check(decimal.output == "3.14", "period after a digit inserts a decimal point")
    decimal.key(".")
    decimal.key(code: 51)
    decimal.key(".")
    check(decimal.output == "3.14。", "deleting a decimal point and retyping inserts a Chinese period")
    decimal.type("2.")
    check(decimal.output == "3.14。2.", "a new digit enables decimal punctuation again")
    decimal.key(code: 51)
    decimal.key(" ", code: 49)
    decimal.key(".")
    check(decimal.output.hasSuffix("2 。"), "other input clears the decimal retry context")
    decimal.type("5")
    decimal.key(code: 123)
    decimal.key(".")
    check(decimal.output.hasSuffix("5。"), "cursor movement clears the numeric context")
    decimal.type("6")
    decimal.deactivate()
    decimal.key(".")
    check(decimal.output.hasSuffix("6。"), "deactivation clears the numeric context")
    decimal.type("7")
    decimal.key(".", capsLock: true)
    check(decimal.output.hasSuffix("7."), "Caps Lock preserves ASCII punctuation")

    var tones = Session(wubiCandidates: { code in
        code == "p" ? [.init(text: "之", remainingCode: "")] : []
    })
    tones.type("p?Ni3 hao3")
    check(tones.marked == "p?Ni3 hao3" && tones.output.isEmpty, "tone entry overrides Wubi candidates and keeps spaces")
    tones.key("\r", code: 36)
    check(tones.output == "Nǐ hǎo" && tones.marked.isEmpty, "Return commits marked Pinyin")
    tones.tapRightShift()
    tones.type("p?liu2gui4'ou3 nv3ma5")
    tones.key("\r", code: 76)
    check(tones.output == "Nǐ hǎoliúguì'ǒu nǚma", "tone placement, syllable boundaries, umlaut and neutral tone work in Pinyin mode")
    tones.type("p?ma")
    tones.key("\r", code: 36)
    check(tones.beeps == 1 && tones.marked == "p?ma", "incomplete tone entry stays editable")
    tones.key("", code: 51)
    tones.type("a1")
    tones.key("", code: 36)
    check(tones.output.hasSuffix("mā"), "Backspace can correct an unfinished syllable")
    tones.type("p?ma2")
    tones.tapLeftShift()
    check(tones.marked.isEmpty && tones.output.hasSuffix("mā"), "mode changes discard unconfirmed tone entry")

    var manyReadings = InputEngine(lookup: { _ in [] }, readings: { _ in ["a", "ai", "an", "ang", "ao"] })
    _ = manyReadings.handle(InputKey(text: "a"))
    _ = manyReadings.handle(InputKey(text: "*"))
    _ = manyReadings.receiveExternal([String(repeating: "重", count: 12)], request: manyReadings.externalRequest!)
    _ = manyReadings.handle(InputKey(code: 49))
    check(manyReadings.candidateCount == 244_140_625 && manyReadings.visibleCandidates.count == 5,
          "hundreds of millions of pronunciations expose only one page without materializing all combinations")
    check(manyReadings.candidate(at: manyReadings.candidateCount - 1)?.text == Array(repeating: "ao", count: 12).joined(separator: " "),
          "lazy pronunciation access reaches the final combination")
    _ = manyReadings.handle(InputKey(text: "."))
    check(manyReadings.page == 1 && manyReadings.visibleCandidates.first == manyReadings.candidate(at: 5),
          "pronunciation paging indexes into combinations directly")
    let picked = manyReadings.handle(InputKey(text: "3"))
    check(picked.effects == [.savePhrase(String(repeating: "重", count: 12), manyReadings.candidate(at: 7)!.text)],
          "numeric selection on lazy pages keeps its absolute index")

    var collector = InputEngine(lookup: { _ in ["普通词"] }, readings: { _ in ["chong", "zhong"] })
    _ = collector.handle(InputKey(text: "a"))
    let query = collector.handle(InputKey(text: "*"))
    let request = collector.externalRequest!
    check(query.effects.contains(.queryExternal("a", request)), "asterisk queries even with ordinary candidates")
    check(collector.receiveExternal(["重重"], request: request), "external results accepted")
    let choose = collector.handle(InputKey(text: " ", code: 49))
    check(choose.effects == [.refresh] && collector.choices.count == 4, "word selection offers all polyphonic combinations")
    _ = collector.handle(InputKey(code: 125))
    let save = collector.handle(InputKey(text: " ", code: 49))
    check(save.effects == [.savePhrase("重重", "chong zhong")], "confirm pronunciation saves without premature insertion")
    check(collector.finishPhrase("重重") == [.insert("重重")] && collector.code.isEmpty, "saved word commits and clears composition")
    var pinyinCollector = Session(pinyinLookup: { _ in ["西安"] })
    pinyinCollector.tapRightShift()
    pinyinCollector.type("xi'an")
    let pinyinQuery = pinyinCollector.key("*")
    check(pinyinCollector.engine.externalRequest.map {
        pinyinQuery.effects.contains(.queryExternal("xi'an", $0, pinyin: true))
    } == true, "asterisk queries long pinyin with an explicit syllable boundary")
    _ = pinyinCollector.key(code: 53)
    check(pinyinCollector.engine.code == "xi'an" && pinyinCollector.engine.externalRequest == nil,
          "cancelling pinyin expansion restores the original spelling")
    var iceCollector = InputEngine(lookup: { _ in [] })
    _ = iceCollector.handle(InputKey(text: "a"))
    _ = iceCollector.handle(InputKey(text: "*"))
    let iceRequest = iceCollector.externalRequest!
    _ = iceCollector.receiveExternal(["重重"], request: iceRequest, readings: ["重": ["zhong", "chong"]])
    _ = iceCollector.handle(InputKey(text: " ", code: 49))
    check(iceCollector.choices.count == 4, "external character readings support words missing resident readings")
    _ = iceCollector.handle(InputKey(code: 53))
    check(!iceCollector.collectingPhrase, "cancel clears external readings and phrase selection")
    _ = collector.handle(InputKey(text: "a"))
    _ = collector.handle(InputKey(text: "*"))
    let stale = collector.externalRequest!
    _ = collector.handle(InputKey(text: "b"))
    check(!collector.receiveExternal(["过期"], request: stale) && collector.code == "ab", "editing invalidates pending query")
    _ = collector.handle(InputKey(text: "*"))
    _ = collector.handle(InputKey(code: 53))
    check(!collector.collectingPhrase && collector.code == "ab", "escape restores original composition")

    var session = Session()
    session.type("imde")
    check(session.output.isEmpty && session.marked == "imde", "unique four-code candidate must not auto-commit")
    session.key(" ", code: 49)
    check(session.output == "没有" && session.marked.isEmpty, "Chinese space selects without extra space")

    session = Session(wubiCandidates: { code in
        code == "u" ? [InputCandidate(text: "立", remainingCode: "")] : []
    })
    session.type("u+2318")
    check(session.output.isEmpty && session.marked == "u+2318", "Unicode prefix takes precedence over a Wubi candidate")
    session.key("\r", code: 36)
    check(session.output == "⌘" && session.marked.isEmpty, "Return commits the Unicode scalar")
    session.tapRightShift()
    session.type("U+1F600")
    session.key(" ", code: 49)
    check(session.output == "⌘😀", "Pinyin mode accepts uppercase hexadecimal and supplementary scalars")
    session.type("u+2324")
    session.key(code: 51)
    session.key("5")
    session.key("\r", code: 76)
    check(session.output == "⌘😀⌥", "Backspace edits the scalar and keypad Enter commits it")
    session.type("u+2318")
    session.key(code: 53)
    check(session.marked.isEmpty && session.output == "⌘😀⌥", "Escape cancels Unicode input")
    for invalid in ["u+", "u+D800", "u+110000"] {
        let beeps = session.beeps
        session.type(invalid)
        session.key("\r", code: 36)
        check(session.beeps == beeps + 1 && session.marked == invalid && session.output == "⌘😀⌥",
              "Invalid Unicode confirmation beeps and preserves the composition")
        session.key(code: 53)
    }
    let beeps = session.beeps
    session.type("u++23G18")
    check(session.beeps == beeps + 2 && session.marked == "u+2318", "Non-hexadecimal keys beep without changing the code")
    session.key(" ", code: 49)
    check(session.output == "⌘😀⌥⌘", "The retained hexadecimal digits still commit")
    session.type("u+10FFFF0")
    check(session.beeps == beeps + 3 && session.marked == "u+10FFFF", "A seventh digit beeps without changing the code")
    session.deactivate()
    check(session.marked.isEmpty && session.output == "⌘😀⌥⌘", "Deactivation discards unconfirmed Unicode input")

    session = Session()
    session.type("u?right arrow")
    let firstSearch = session.engine.unicodeSearchRequest!
    let rightArrow = InputCandidate(text: "→", remainingCode: "U+2192")
    let doubleArrow = InputCandidate(text: "⇒", remainingCode: "U+21D2")
    check(session.marked == "u?right arrow" && session.output.isEmpty, "Unicode search keeps spaces in the query")
    session.key(code: 51)
    let updatedSearch = session.engine.unicodeSearchRequest!
    check(!session.engine.receiveUnicode([rightArrow], request: firstSearch), "Unicode search ignores stale results")
    let searchResults = Array(repeating: rightArrow, count: InputEngine.pageSize) + [doubleArrow]
    check(session.engine.receiveUnicode(searchResults, request: updatedSearch), "Unicode search shows current results")
    session.key(".")
    check(session.engine.page == 1 && session.marked == "u?right arro", "Period advances the search page without editing the query")
    session.key(",")
    check(session.engine.page == 0 && session.marked == "u?right arro", "Comma returns to the previous search page")
    session.key(".")
    session.key(code: 125)
    session.key("\r", code: 36)
    check(session.marked.isEmpty && session.output == "⇒", "Return inserts the selected search result")
    session.type("u?command")
    let cancelledSearch = session.engine.unicodeSearchRequest!
    session.key(code: 53)
    check(session.marked.isEmpty && !session.engine.receiveUnicode([rightArrow], request: cancelledSearch),
          "Escape exits Unicode search and rejects pending results")

    session = Session()
    session.type("imde")
    session.key("x")
    check(session.output.isEmpty && session.marked == "imdex", "fifth letter stays in preedit instead of committing Chinese or English")
    check(session.engine.choices.isEmpty, "English preedit hides candidates")
    session.key(" ", code: 49)
    check(session.output == "imdex" && session.marked.isEmpty, "space commits whole English word without trailing space")

    session = Session()
    session.type("hello")
    check(session.output.isEmpty && session.marked == "hello", "unknown prefixes continue accumulating")
    session.key("\r", code: 36)
    check(session.output == "hello" && session.marked.isEmpty, "Return commits English without newline")
    session.type("q")
    session.key(" ", code: 49)
    session.type("world")
    session.key(" ", code: 49)
    check(session.output == "hello我world", "English-Chinese-English mixed input")

    session = Session()
    session.type("xyz")
    check(session.marked == "xyz" && session.output.isEmpty, "unknown sequences below four letters remain marked")
    session.key(" ", code: 49)
    check(session.output == "xyz", "short unknown sequence commits raw")

    session = Session()
    session.type("OpenAI2026's-test")
    check(session.marked == "OpenAI2026's-test" && session.output.isEmpty, "mixed-case alphanumeric English word remains marked")
    session.key("\r", code: 76)
    check(session.output == "OpenAI2026's-test", "keypad Enter commits raw English")

    session = Session()
    session.type("imdex")
    session.key("\u{7f}", code: 51)
    check(session.marked == "imde" && session.engine.choices == ["没有"], "Backspace restores Chinese candidates")
    session.key(" ", code: 49)
    check(session.output == "没有", "restored candidate can be selected")

    session = Session()
    session.type("hello")
    session.key("\u{1b}", code: 53)
    check(session.marked.isEmpty && session.output.isEmpty && session.engine.code.isEmpty, "Escape cancels English without committing")
    session.type("q")
    session.key("\u{7f}", code: 51)
    check(session.marked.isEmpty && session.engine.choices.isEmpty, "Backspace to empty clears preedit")
    check(!session.key("\u{7f}", code: 51).handled, "Backspace with empty preedit passes through")

    session = Session()
    session.type("q")
    session.key("2")
    check(session.output == "金", "numeric candidate selection")
    session.type("q")
    session.key("9")
    check(session.marked == "q" && session.output == "金", "invalid candidate number leaves preedit intact")
    session.key("\r", code: 36)
    check(session.output == "金q", "Return preserves raw text even for valid Chinese code")

    session = Session()
    session.type("a")
    session.key(".")
    check(session.engine.page == 1, "next page")
    session.key(".")
    check(session.engine.page == 2, "third page contains remaining candidates")
    session.key(".")
    check(session.engine.page == 2, "last page is clamped")
    session.key("2")
    check(session.output == "候选12" && session.engine.page == 0, "number selects from current page and resets page")
    session.type("a")
    session.key(".")
    session.key(" ", code: 49)
    check(session.output == "候选12候选6", "space selects first candidate on current page")
    session.type("a")
    session.key(",")
    check(session.engine.page == 0, "first page is clamped")
    session.key("", code: 125)
    session.key("", code: 126)
    check(session.engine.page == 0, "Down and Up restore original selection")
    session.key(".")
    session.type("b")
    check(session.engine.page == 0 && session.marked == "ab", "typing resets candidate page")

    session = Session()
    session.type("q")
    session.key(";")
    check(session.output == "我；" && session.marked.isEmpty, "punctuation commits candidate then Chinese punctuation")
    session.key("\"")
    session.type("q")
    session.key(" ", code: 49)
    session.key("\"")
    check(session.output == "我；“我”", "quote pairs survive normal commits")
    session.key(".", capsLock: true)
    check(session.output == "我；“我”.", "Caps Lock punctuation stays ASCII")

    session = Session()
    session.type("q")
    let shortcut = session.key("c", shortcut: true)
    check(!shortcut.handled && session.output == "我" && session.marked.isEmpty, "shortcuts commit composition then pass through")
    session.type("hello")
    session.deactivate()
    check(session.output == "我hello" && session.marked.isEmpty, "deactivation commits English once")
    session.deactivate()
    check(session.output == "我hello", "repeated commit is idempotent")
    session.key("\"")
    session.deactivate()
    session.key("\"")
    check(session.output.hasSuffix("““"), "deactivation resets quote pairing")

    session = Session()
    check(!session.key(" ", code: 49).handled && session.output == " ", "space with empty preedit passes through")
    check(!session.key("\r", code: 36).handled && session.output == " \n", "Return with empty preedit passes through")
    session.key("A", capsLock: true)
    check(session.marked.isEmpty && session.output == " \nA", "Caps Lock text bypasses composition")
    session.type("q")
    session.key("\t", code: 48)
    check(session.output == " \nA我\t", "Tab commits candidate and passes through")

    for pinyinMode in [false, true] {
        session = Session(pinyinLookup: { $0 == "z" ? ["在"] : [] })
        if pinyinMode { session.tapRightShift() }
        session.type("z")
        let tab = session.key("\t", code: 48)
        check(tab.handled && tab.effects == [.insert("\t")] && session.output == "\t"
              && session.engine.code.isEmpty && session.marked.isEmpty,
              "z followed by Tab inserts a literal tab and clears composition")
        check(!session.key("\t", code: 48).handled, "Tab without a prefix passes through")
        session.type("zz")
        check(!session.key("\t", code: 48).handled, "Tab after a longer code passes through")
    }

    session = Session()
    session.type("a")
    session.key("", code: 126)
    check(session.engine.selectedIndex == 0, "Up at first candidate is clamped")
    session.key("", code: 125)
    check(session.engine.selectedIndex == 1 && session.engine.page == 0 && session.output.isEmpty,
          "Down selects candidate 2 instead of paging")
    session.key("", code: 125)
    check(session.engine.selectedIndex == 2 && session.engine.page == 0, "Down selects candidate 3")
    session.key("", code: 126)
    check(session.engine.selectedIndex == 1, "Up moves selection back one candidate")
    session.key(" ", code: 49)
    check(session.output == "候选2", "space commits arrow-selected candidate")

    session = Session()
    session.type("a")
    for _ in 0..<5 { session.key("", code: 125) }
    check(session.engine.selectedIndex == 5 && session.engine.page == 1, "Down crosses page after candidate 5")
    session.key("", code: 126)
    check(session.engine.selectedIndex == 4 && session.engine.page == 0, "Up crosses back to candidate 5")
    for _ in 0..<10 { session.key("", code: 125) }
    check(session.engine.selectedIndex == 11, "Down clamps at final candidate")
    session.key(" ", code: 49)
    check(session.output == "候选12", "space commits last selected candidate")

    session = Session()
    session.type("a")
    session.key(".")
    check(session.engine.page == 1 && session.marked == "a" && session.output.isEmpty,
          "period pages instead of inserting punctuation")
    session.key(",")
    check(session.engine.page == 0 && session.marked == "a", "comma goes to previous page")
    session.key(",")
    check(session.engine.page == 0 && session.output.isEmpty, "comma at first page does not insert punctuation")
    session.key("。")
    check(session.engine.page == 1, "Chinese period also pages")
    session.key("，")
    check(session.engine.page == 0, "Chinese comma also pages")
    session.key(".")
    session.key(" ", code: 49)
    check(session.output == "候选6", "space selects first candidate on destination page")
    session.type("a")
    session.key(".")
    session.key("3")
    check(session.output == "候选6候选8", "numbers select from destination page")

    session = Session()
    session.type("a")
    for digit in ["6", "7", "8", "9"] { session.key(digit) }
    check(session.output.isEmpty && session.marked == "a", "numbers beyond five do not select invisible candidates")
    session.key("5")
    check(session.output == "候选5", "number five selects final visible candidate")
    session.type("a")
    session.key(".")
    session.key("6")
    check(session.output == "候选5" && session.marked == "a", "number six cannot select a candidate on next page")
    session.key(".")
    check(session.engine.page == 2 && session.engine.selectedIndex == 10, "third page starts at candidate eleven")
    session.key("3")
    check(session.output == "候选5" && session.marked == "a", "missing candidate on partial final page does not commit")
    session.key("2")
    check(session.output == "候选5候选12", "partial final page candidate selection")

    for removed in [InputKey(code: 123), InputKey(code: 124), InputKey(code: 116),
                    InputKey(code: 121), InputKey(text: "-"), InputKey(text: "=")] {
        var removedSession = Session()
        removedSession.type("a")
        let result = removedSession.key(removed.text, code: removed.code)
        check(!result.handled && removedSession.engine.page == 0,
              "removed paging key passes through: \(removed)")
    }

    session = Session()
    session.type("a")
    session.key(".")
    session.type("b")
    check(session.engine.page == 0 && session.engine.choices.isEmpty, "new input resets candidate page")
    session.key("\u{7f}", code: 51)
    check(session.engine.page == 0 && session.engine.choices.count == 12, "Backspace restores candidates on first page")
    session.key(".")
    session.key("\u{1b}", code: 53)
    check(session.engine.selectedIndex == 0 && session.marked.isEmpty, "Escape resets paging")
    session.type("hello")
    session.key(",")
    session.key(".")
    session.key("", code: 125)
    session.key("", code: 126)
    check(session.marked == "hello,." && session.engine.page == 0 && session.output.isEmpty,
          "paging keys preserve English preedit without candidates")
    session = Session()
    session.key(",")
    session.key(".")
    check(session.output == "，。", "comma and period without preedit insert Chinese punctuation")
    check(!session.key("", code: 125).handled && !session.key("", code: 126).handled,
          "Up/Down with empty preedit pass through")
    session.type("a")
    session.key("<")
    check(session.output == "，。候选1《", "Shift-comma still inserts book-title punctuation")

    session = Session()
    session.key("\"")
    check(session.output == "“" && session.hints == ["左"], "opening double quote emits matching hint")
    session.key("\"")
    check(session.output == "“”" && session.hints.last == "右", "closing double quote emits matching hint")
    session.key("'")
    check(session.hints.last == "左", "opening single quote hint")
    session.key("'")
    check(session.hints.last == "右" && session.hints.count == 4, "closing single quote hint")
    session.key(",")
    check(session.hints.count == 4, "ordinary punctuation has no quote hint")
    session.key("\"", capsLock: true)
    check(session.hints.count == 4 && session.output.hasSuffix("\""), "ASCII quote has no Chinese quote hint")
    session.type("hello")
    session.key("'")
    check(session.marked == "hello'" && session.hints.count == 4, "English apostrophe in preedit has no quote hint")

    session = Session()
    session.type("q")
    let quote = session.key("\"")
    check(quote.effects == [.insert("我"), .insert("“"), .quoteHint("左")],
          "hint follows Chinese candidate and actual quote insertion")
    check(session.output == "我“" && session.marked.isEmpty, "hint never inserts explanatory text into document")
    session = Session()
    session.modifiers(leftDown: true)
    check(!session.engine.englishMode, "Shift down alone waits for release")
    session.modifiers(leftDown: false)
    check(session.engine.englishMode && session.modeHints == ["英"], "left Shift tap enables English with hint")
    let direct = session.key("q")
    check(!direct.handled && direct.effects.isEmpty && session.output == "q" && session.marked.isEmpty,
          "English letters go directly to client without preedit")
    session.type("Hello123,.'\"")
    check(session.output == "qHello123,.'\"" && session.hints.isEmpty && session.marked.isEmpty,
          "English mode preserves letters digits punctuation and quotes")
    session.key(" ", code: 49)
    session.key("\r", code: 36)
    check(session.output.hasSuffix(" \n"), "English space and Return pass directly to client")
    check(!session.key("", code: 125).handled, "English navigation is not intercepted")
    let englishShortcut = session.key("c", shortcut: true)
    check(!englishShortcut.handled && englishShortcut.effects.isEmpty, "English shortcuts pass through")
    session.tapLeftShift()
    check(!session.engine.englishMode && session.modeHints == ["英", "五"], "second left Shift tap restores Chinese")
    session.type("q")
    session.key(" ", code: 49)
    check(session.output.hasSuffix("我") && session.marked.isEmpty, "Chinese composition works after switching back")

    session = Session()
    session.type("q")
    session.tapLeftShift()
    check(session.output == "q" && session.marked.isEmpty && session.engine.englishMode,
          "switching to English preserves unfinished raw text instead of choosing Chinese")
    session.key("\u{7f}", code: 51)
    check(session.output.isEmpty && session.marked.isEmpty, "English Backspace edits client directly")
    session.deactivate()
    check(session.engine.englishMode, "deactivation does not reset language preference")

    session = Session()
    session.modifiers(leftDown: true)
    session.key("A")
    session.modifiers(leftDown: false)
    check(!session.engine.englishMode && session.marked == "A" && session.modeHints.isEmpty,
          "Shift-letter chord does not toggle mode")
    session.key("\u{1b}", code: 53)
    session.modifiers(leftDown: true)
    session.key("?")
    session.modifiers(leftDown: false)
    check(!session.engine.englishMode && session.output == "？", "Shift-symbol chord does not toggle mode")
    session.tapRightShift()
    check(session.engine.pinyinMode && !session.engine.englishMode, "right Shift switches Pinyin without enabling English")
    session.tapRightShift()
    check(!session.engine.pinyinMode, "second right Shift restores Wubi")
    session.modifiers(leftDown: true, shortcut: true)
    session.modifiers(leftDown: false, shortcut: true)
    check(!session.engine.englishMode, "Command-Control-Option with Shift does not toggle")
    session.modifiers(leftDown: true)
    session.modifiers(code: 55, leftDown: true, shortcut: true)
    session.modifiers(code: 55, leftDown: true)
    session.modifiers(leftDown: false)
    check(!session.engine.englishMode, "another modifier pressed during Shift cancels tap")
    session.modifiers(leftDown: true)
    session.modifiers(code: 60, leftDown: true, other: true)
    session.modifiers(leftDown: false, other: true)
    session.modifiers(code: 60, leftDown: false)
    check(!session.engine.englishMode, "holding both Shift keys does not toggle")
    session.modifiers(leftDown: true)
    session.deactivate()
    session.modifiers(leftDown: false)
    check(!session.engine.englishMode, "deactivation cancels a pending Shift tap")
    session.tapLeftShift()
    check(session.engine.englishMode, "Shift tap still works after interrupted tap")
    session.modifiers(leftDown: true)
    session.key("B")
    session.modifiers(leftDown: false)
    check(session.engine.englishMode && session.output.hasSuffix("B") && session.marked.isEmpty,
          "Shift-uppercase in English remains direct English input")
    print("PASS: preedit, mixed input, selection, punctuation, quote hints and Shift mode regressions")
}

func runInlineManualPhraseTests() {
    var engine = InputEngine(lookup: { ["q": ["我"], "v": ["好"], "x": ["重"]][$0] ?? [] },
        pinyinLookup: { $0 == "hao" ? ["好"] : [] },
        readings: { ["我": ["wo"], "好": ["hao"], "重": ["zhong", "chong"]][String($0)] ?? [] })
    func enter(_ engine: inout InputEngine) {
        _ = engine.handle(InputKey(text: "z"))
        check(!engine.editingManualPhrase, "z alone does not enter the private editor")
        let effects = engine.handle(InputKey(text: "m")).effects
        check(engine.manualBuffer == "" && engine.code.isEmpty && effects == [.refresh], "zm immediately enters a private empty editor")
        check(engine.markedText == "\u{200b}", "private editor keeps a non-empty native composition for command-key routing")
    }
    enter(&engine)
    for key in [InputKey(text: "1"), InputKey(text: "."), InputKey(code: 125), InputKey(text: "!"), InputKey(code: 48)] {
        check(engine.handle(key).handled && engine.manualBuffer == "", "empty editor consumes selection, punctuation and navigation without leaking to the app")
    }
    _ = engine.handle(InputKey(text: "q"))
    check(engine.handle(InputKey(code: 36)).effects == [.refresh] && engine.manualBuffer == "我" && !engine.choosingManualReading,
          "return with unfinished code confirms a word into the private buffer first")
    _ = engine.handle(InputKey(text: "x"))
    check(engine.handle(InputKey(text: "1")).effects == [.refresh] && engine.manualBuffer == "我重", "numeric candidates append private text without app insertion")
    _ = engine.handle(InputKey(code: 36))
    check(engine.choosingManualReading && engine.visibleCandidates.map(\.text) == ["wo zhong", "wo chong"], "return on completed phrase opens lazy pronunciation candidates")
    _ = engine.handle(InputKey(code: 125))
    check(engine.selectedIndex == 1, "arrows navigate pronunciation candidates even with no active code")
    check(engine.handle(InputKey(code: 49)).effects == [.savePhrase("我重", "wo chong")], "space saves the selected manual pronunciation")
    check(engine.finishPhrase("我重") == [.refresh, .modeHint("已添加：我重")] && !engine.editingManualPhrase && engine.code.isEmpty,
          "manual save exits without inserting the draft into the original app")
    enter(&engine)
    _ = engine.handle(InputKey(text: "q"))
    _ = engine.handle(InputKey(code: 49))
    _ = engine.handle(InputKey(code: 36))
    _ = engine.handle(InputKey(code: 53))
    check(engine.manualBuffer == "我" && !engine.choosingManualReading, "escape from pronunciations returns to editing and preserves the phrase")
    _ = engine.handle(InputKey(code: 51))
    check(engine.manualBuffer == "", "backspace removes the last committed character when code is empty")
    _ = engine.handle(InputKey(code: 53))
    check(!engine.editingManualPhrase && engine.markedText.isEmpty, "escape from editor discards the phrase and clears its routing placeholder")
    enter(&engine)
    _ = engine.handle(InputKey(text: "q"))
    _ = engine.handle(InputKey(code: 51))
    check(engine.manualBuffer == "" && engine.code.isEmpty, "backspace removes pending code before committed characters")
    _ = engine.handle(InputKey(text: "unknown"))
    check(engine.code.isEmpty, "unsupported text cannot enter the client app during manual editing")
    _ = engine.handle(InputKey(text: "b"))
    check(engine.handle(InputKey(code: 36)).effects == [.modeHint("请先选择有效的汉字候选，或删除当前编码")], "unknown code never becomes raw client text")
    _ = engine.handle(InputKey(code: 51))
    _ = engine.handle(InputKey(text: "q"))
    _ = engine.handle(InputKey(code: 49))
    _ = engine.handle(InputKey(code: 60, isModifierChange: true, rightShiftDown: true))
    _ = engine.handle(InputKey(code: 60, isModifierChange: true))
    check(engine.pinyinMode && engine.manualBuffer == "我", "right Shift changes input mode without leaving the private editor")
    for c in "hao" { _ = engine.handle(InputKey(text: String(c))) }
    _ = engine.handle(InputKey(code: 49))
    check(engine.manualBuffer == "我好", "Pinyin selections append to the same phrase buffer")
    check(engine.deactivate() == [.refresh] && !engine.editingManualPhrase, "deactivation discards a draft without committing it to another app")
    engine = InputEngine(lookup: { _ in [] })
    enter(&engine)
    check(!engine.handle(InputKey(text: "c", shortcut: true)).handled && !engine.editingManualPhrase,
          "application shortcuts cancel the private editor and remain available")
    engine = InputEngine(lookup: { $0 == "q" ? ["我"] : [] }, readings: { _ in ["wo"] }, containsPhrase: { $0 == "我" })
    enter(&engine)
    _ = engine.handle(InputKey(text: "q"))
    _ = engine.handle(InputKey(code: 49))
    let duplicate = engine.handle(InputKey(code: 36))
    check(duplicate.effects == [.modeHint("词条已存在：我")] && !engine.choosingManualReading && engine.manualBuffer == "我",
          "existing dictionary words cannot enter pronunciation selection and remain editable")
    print("PASS: zm inline editor, private text routing, pronunciation selection, cancellation and mode switching")
}
