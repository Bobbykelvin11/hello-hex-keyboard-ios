import XCTest
@testable import DictationCore

/// v1.8 features: synonyms, Smart Formatting (math, units, phone, dates), personalization, toggles.
final class FeatureTests: XCTestCase {
    static let thesaurus: Thesaurus = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Shared/thesaurus_en.txt")
        let data = try! Data(contentsOf: url)
        XCTAssertLessThan(data.count, 2_000_000)
        return Thesaurus(table: Thesaurus.parse(data))
    }()

    // MARK: Synonyms

    func testSynonyms() {
        let t = Self.thesaurus
        XCTAssertTrue(t.synonyms(for: "beautiful").contains("lovely"))
        XCTAssertTrue(t.synonyms(for: "angry").contains("furious"))
        XCTAssertTrue(t.synonyms(for: "think").contains("believe"))
        XCTAssertTrue(t.synonyms(for: "help").contains("assist"))
        XCTAssertTrue(t.synonyms(for: "start").contains("begin"))
        XCTAssertEqual(t.synonyms(for: "Beautiful").first?.first?.isUppercase, true)       // case follows the word
        XCTAssertEqual(t.synonyms(for: "ANGRY").first, t.synonyms(for: "angry").first?.uppercased())
        XCTAssertEqual(t.synonyms(for: "qzxv"), [])
        XCTAssertEqual(t.synonyms(for: ""), [])
        XCTAssertLessThanOrEqual(t.synonyms(for: "good", limit: 3).count, 3)
        XCTAssertFalse(t.synonyms(for: "happy").contains("happy"))
    }

    // MARK: Smart Formatting

    func testMath() {
        XCTAssertEqual(SmartFormat.suggest("12*3=")?.insert, " 36")
        XCTAssertEqual(SmartFormat.suggest("12*3=")?.display, "= 36")
        XCTAssertEqual(SmartFormat.suggest("it costs 12*3 = ")?.insert, "36")
        XCTAssertEqual(SmartFormat.math("2+3*4=")?.insert, " 14")
        XCTAssertEqual(SmartFormat.math("(2+3)*4=")?.insert, " 20")
        XCTAssertEqual(SmartFormat.math("10/4=")?.insert, " 2.5")
        XCTAssertEqual(SmartFormat.math("1,200+300=")?.insert, " 1,500")
        XCTAssertEqual(SmartFormat.math("15% * 200=")?.insert, " 30")
        XCTAssertEqual(SmartFormat.math("2^10=")?.insert, " 1,024")
        XCTAssertEqual(SmartFormat.math("7÷2=")?.insert, " 3.5")
        XCTAssertEqual(SmartFormat.math("3x4=")?.insert, " 12")
        XCTAssertEqual(SmartFormat.math("1/3=")?.insert, " 0.3333")
        XCTAssertNil(SmartFormat.math("5/0="))
        XCTAssertNil(SmartFormat.math("12="))           // no operator
        XCTAssertNil(SmartFormat.math("a = b="))
        XCTAssertNil(SmartFormat.math("2+*3="))
        XCTAssertNil(SmartFormat.math("12*3"))          // no "="
    }

    func testUnits() {
        let km = SmartFormat.suggest("I ran 5 km")
        XCTAssertEqual(km?.kind, .unit)
        XCTAssertEqual(km?.display, "≈ 3.11 mi")
        XCTAssertEqual(km?.delete, 4)
        XCTAssertEqual(km?.insert, "5 km (3.11 mi)")
        XCTAssertEqual(SmartFormat.unit("it's 30c ")?.insert, "30c (86 °F) ")
        XCTAssertEqual(SmartFormat.unit("100 °F")?.display, "≈ 37.78 °C")
        XCTAssertEqual(SmartFormat.unit("10 lbs")?.display, "≈ 4.54 kg")
        XCTAssertEqual(SmartFormat.unit("6 feet")?.display, "≈ 1.83 m")
        XCTAssertEqual(SmartFormat.unit("60 mph")?.display, "≈ 96.56 km/h")
        XCTAssertEqual(SmartFormat.unit("2 miles")?.display, "≈ 3.22 km")
        XCTAssertNil(SmartFormat.unit("I have 5 in"))   // "5 in the box"
        XCTAssertNil(SmartFormat.unit("plan c"))
        XCTAssertNil(SmartFormat.unit("A4 m"))
        XCTAssertNil(SmartFormat.unit("hello"))
        XCTAssertNil(SmartFormat.unit("5 apples"))
    }

    func testPhone() {
        let p = SmartFormat.suggest("call me 5551234567")
        XCTAssertEqual(p?.kind, .phone)
        XCTAssertEqual(p?.insert, "(555) 123-4567")
        XCTAssertEqual(p?.delete, 10)
        XCTAssertEqual(SmartFormat.phone("15551234567 ")?.insert, "+1 (555) 123-4567 ")
        XCTAssertEqual(SmartFormat.phone("+15551234567")?.insert, "+1 (555) 123-4567")
        XCTAssertNil(SmartFormat.phone("0551234567"))
        XCTAssertNil(SmartFormat.phone("12345"))
        XCTAssertNil(SmartFormat.phone("order #55512345678"))
        XCTAssertNil(SmartFormat.phone("v5551234567"))
    }

    func testDates() {
        XCTAssertEqual(SmartFormat.suggest("see you 11/28/2026")?.insert, "November 28, 2026")
        XCTAssertEqual(SmartFormat.date("12/25 ")?.insert, "December 25 ")
        XCTAssertEqual(SmartFormat.date("2026-01-05")?.display, "January 5, 2026")
        XCTAssertEqual(SmartFormat.date("2/29/24")?.display, "February 29, 2024")
        XCTAssertNil(SmartFormat.date("2/29/2025"))
        XCTAssertNil(SmartFormat.date("13/01/2026"))
        XCTAssertNil(SmartFormat.date("4/31"))
        XCTAssertNil(SmartFormat.date("hello"))
    }

    func testSmartOptionsAreRespected() {
        XCTAssertNil(SmartFormat.suggest("12*3=", options: .init(math: false)))
        XCTAssertNil(SmartFormat.suggest("5 km", options: .init(units: false)))
        XCTAssertNil(SmartFormat.suggest("5551234567", options: .init(phone: false)))
        XCTAssertNil(SmartFormat.suggest("11/28/2026", options: .init(dates: false)))
        XCTAssertNil(SmartFormat.suggest("just a normal sentence "))
    }

    // MARK: Personalized corrections

    func testPersonalLearning() {
        var m = PersonalModel()
        let known: (String) -> Bool = { AutocorrectTests.ranks[$0] != nil }
        for _ in 0..<2 { m.recordTyped("Zendaya") }
        XCTAssertFalse(m.protectedWords(known: known).contains("zendaya"))
        m.recordTyped("zendaya")
        XCTAssertTrue(m.protectedWords(known: known).contains("zendaya"))          // learned after 3
        for _ in 0..<5 { m.recordTyped("the") }
        XCTAssertFalse(m.protectedWords(known: known).contains("the"))              // known words aren't "protected"
        m.recordRejected("teh")
        XCTAssertFalse(m.protectedWords(known: known).contains("teh"))
        m.recordRejected("teh")
        XCTAssertTrue(m.protectedWords(known: known).contains("teh"))               // undone twice: stop
        m.recordAccepted("wanna", fix: "want to")
        XCTAssertNil(m.learnedFixes["wanna"])
        m.recordAccepted("wanna", fix: "want to")
        XCTAssertEqual(m.learnedFixes["wanna"], "want to")
        XCTAssertEqual(m.completion(for: "ze"), "zendaya")
        XCTAssertNil(m.completion(for: "z"))
        m.recordTyped("http://x")                                                   // not a word: ignored
        XCTAssertNil(m.typed["http://x"])
        let data = try! JSONEncoder().encode(m)
        XCTAssertEqual(try! JSONDecoder().decode(PersonalModel.self, from: data), m)  // persists
        m.reset()
        XCTAssertEqual(m, PersonalModel())
    }

    // MARK: Toggles

    func testToggleDefaultsAndOrder() {
        let v = PrefValues()
        XCTAssertFalse(v[.undoAutocorrection])
        XCTAssertEqual(Pref.undoAutocorrection.caption, "Tapping the backspace key after autocorrect will undo autocorrection.")
        XCTAssertEqual(Pref.smartFormatting.caption, "Math results, units, phone numbers, and more")
        XCTAssertTrue(v[.useSystemFeedback])
        XCTAssertTrue(v[.swipeTyping] && v[.autocorrection] && v[.emojiKey] && v[.completionsBar] && v[.characterPreview])
        XCTAssertFalse(v[.showLowercaseKeys])
        XCTAssertEqual(Pref.groups.count, 4)
        XCTAssertEqual(Pref.groups[0], [.toggle(.emojiKey), .toggle(.suggestEmojis), .toggle(.synonyms), .toggle(.synonymsAfterDelay)])
        XCTAssertEqual(Pref.groups[1].first, .toggle(.swipeTyping))
        XCTAssertEqual(Pref.groups[1].last, .toggle(.undoAutocorrection))
        // every toggle appears exactly once (main list or a sub-screen)
        var seen: [Pref] = []
        for g in Pref.groups { for r in g { if case .toggle(let p) = r { seen.append(p) } } }
        seen += Pref.smartScreen + Pref.feedbackScreen
        XCTAssertEqual(Set(seen).count, seen.count)
        XCTAssertEqual(Set(seen), Set(Pref.allCases))
    }

    func testToggleStorageRoundTrip() {
        var store: [String: Any] = ["uppercaseLabels": true, "autocorrect": false]       // pre-1.8 settings
        var v = PrefValues.load { store[$0] }
        XCTAssertFalse(v[.showLowercaseKeys])            // old "uppercase labels" on = lowercase off
        XCTAssertFalse(v[.autocorrection])               // old key kept
        XCTAssertTrue(v[.swipeTyping])                   // new toggle: default
        for p in Pref.allCases { store[p.key] = PrefValues.stored(p, !v[p]) }
        let flipped = PrefValues.load { store[$0] }
        for p in Pref.allCases { XCTAssertEqual(flipped[p], !v[p], p.rawValue) }
        v[.showLowercaseKeys] = true
        XCTAssertEqual(PrefValues.stored(.showLowercaseKeys, true), false)
    }

    func testFeedbackAndGreyedRows() {
        var v = PrefValues()
        XCTAssertTrue(v.feedback.click && v.feedback.haptic)      // system settings decide
        XCTAssertTrue(v.isDisabled(.soundFeedback) && v.isDisabled(.hapticFeedback))
        v[.useSystemFeedback] = false
        v[.soundFeedback] = false
        v[.hapticFeedback] = true
        XCTAssertFalse(v.feedback.click)
        XCTAssertTrue(v.feedback.haptic)
        XCTAssertFalse(v.isDisabled(.soundFeedback))
        v[.smartFormatting] = false
        XCTAssertFalse(v.smart(.smartMath))
        XCTAssertTrue(v.isDisabled(.smartMath))
    }
}
