import XCTest
@testable import DictationCore

final class KeyLayoutsTests: XCTestCase {
    func testEveryLayoutHasAllLettersOnce() {
        let az = Set("abcdefghijklmnopqrstuvwxyz")
        for l in KeyLayoutID.allCases {
            let keys = l.rows.joined().map { $0 }
            XCTAssertEqual(l.letters, az, "\(l.title) must type every letter a-z")
            XCTAssertEqual(Set(keys).count, keys.count, "\(l.title) has a duplicate key")
            XCTAssertEqual(l.rows.count, 3)
            XCTAssertLessThanOrEqual(l.rows[0].count, 10)
            XCTAssertLessThanOrEqual(l.rows[1].count, 10)
            XCTAssertLessThanOrEqual(l.rows[2].count, 9)
            XCTAssertGreaterThanOrEqual(l.rows[2].count, 6)
        }
    }

    func testKnownRows() {
        XCTAssertEqual(KeyLayoutID.qwerty.rows[0].joined(), "qwertyuiop")
        XCTAssertEqual(KeyLayoutID.azerty.rows[0].joined(), "azertyuiop")
        XCTAssertEqual(KeyLayoutID.azerty.rows[1].joined(), "qsdfghjklm")
        XCTAssertEqual(KeyLayoutID.qwertz.rows[0].joined(), "qwertzuiop")
        XCTAssertEqual(KeyLayoutID.qwertz.rows[2].joined(), "yxcvbnm")
        XCTAssertEqual(KeyLayoutID.dvorak.rows[1].joined(), "aoeuidhtns")
        XCTAssertEqual(KeyLayoutID.colemak.rows[1].joined(), "arstdhneio")
        XCTAssertEqual(KeyLayoutID.qwertyEnye.rows[1].last, "ñ")
        XCTAssertEqual(KeyLayoutID.qzerty.rows[0].joined(), "qzertyuiop")
    }

    func testLanguagesAndDefaults() {
        let codes = KeyLanguages.all.map(\.code)
        for c in ["en-US", "en-GB", "fr", "de", "es", "pt", "it", "nl"] { XCTAssertTrue(codes.contains(c), c) }
        XCTAssertEqual(KeyLanguages.language("en-US").defaultLayout, .qwerty)
        XCTAssertEqual(KeyLanguages.language("es").defaultLayout, .qwerty)
        XCTAssertEqual(KeyLanguages.language("fr").defaultLayout, .azerty)
        XCTAssertEqual(KeyLanguages.language("de").defaultLayout, .qwertz)
        XCTAssertEqual(KeyLanguages.language("fr_FR").code, "fr")
        XCTAssertEqual(KeyLanguages.language("xx").code, "en-US")
        XCTAssertTrue(KeyLanguages.language("en-GB").isEnglish)
        XCTAssertFalse(KeyLanguages.language("de").isEnglish)
    }

    func testAutomaticFollowsDictation() {
        var p = LanguagePrefs()
        XCTAssertEqual(p.resolved().code, "en-US")
        XCTAssertEqual(p.layout(), .qwerty)
        p.dictation = "fr"
        XCTAssertEqual(p.resolved().code, "fr")
        XCTAssertEqual(p.layout(), .azerty)
        p.typing = "de"
        XCTAssertEqual(p.resolved().code, "de")
        XCTAssertEqual(p.layout(), .qwertz)
        p.layouts["de"] = KeyLayoutID.dvorak.rawValue
        XCTAssertEqual(p.layout(), .dvorak)
        p.layouts["de"] = "nonsense"
        XCTAssertEqual(p.layout(), .qwertz)   // unknown value falls back to the language default
    }

    func testAccentsFollowTheLanguage() {
        let fr = KeyLanguages.accents(for: KeyLanguages.language("fr"))
        XCTAssertEqual(fr["e"], ["e", "é", "è", "ê", "ë"])
        XCTAssertEqual(fr["c"], ["c", "ç"])
        let de = KeyLanguages.accents(for: KeyLanguages.language("de"))
        XCTAssertTrue(de["u"]!.contains("ü"))
        XCTAssertEqual(de["s"], ["s", "ß"])
        let es = KeyLanguages.accents(for: KeyLanguages.language("es"))
        XCTAssertTrue(es["n"]!.contains("ñ"))
        XCTAssertEqual(es["?"], ["?", "¿"])
        XCTAssertNil(fr["ñ"])
        for l in KeyLanguages.all {
            for (k, v) in KeyLanguages.accents(for: l) { XCTAssertEqual(v.first, k, "\(l.code) \(k)"); XCTAssertLessThanOrEqual(v.count, 8) }
        }
        let en = KeyLanguages.accents(for: KeyLanguages.language("en-US"))
        XCTAssertTrue(en["e"]!.contains("é"))
    }

    func testPrefsRoundTrip() throws {
        var p = LanguagePrefs()
        p.typing = "es"; p.layouts["es"] = KeyLayoutID.qwertyEnye.rawValue
        let d = try JSONEncoder().encode(p)
        XCTAssertEqual(try JSONDecoder().decode(LanguagePrefs.self, from: d), p)
        XCTAssertEqual(p.layout(), .qwertyEnye)
    }
}
