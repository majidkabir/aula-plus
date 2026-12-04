import XCTest
@testable import AulaPlus

final class KeywordReaderTests: XCTestCase {
    private var friday: Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = AulaDate.copenhagen
        return c.date(from: DateComponents(year: 2026, month: 11, day: 13, hour: 9))!
    }

    private func day(_ d: Date?) -> String? {
        guard let d else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = AulaDate.copenhagen
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    func testFindsThingsToBringWithDay() {
        let found = KeywordReader.read("Kære forældre. Vi har haft en dejlig uge. Husk gummistøvler og regntøj på mandag!", sentAt: friday)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.title, "Gummistøvler og regntøj på mandag")
        XCTAssertEqual(day(found.first?.due), "2026-11-16")
    }

    func testReadsDates() {
        XCTAssertEqual(day(KeywordReader.date(in: "tilmelding senest d. 20/11", sentAt: friday)), "2026-11-20")
        XCTAssertEqual(day(KeywordReader.date(in: "betal senest 3. december", sentAt: friday)), "2026-12-03")
        XCTAssertEqual(day(KeywordReader.date(in: "hent i morgen kl 14", sentAt: friday)), "2026-11-14")
        XCTAssertEqual(day(KeywordReader.date(in: "svar senest 5/1", sentAt: friday)), "2027-01-05")
    }

    func testIgnoresPlainNews() {
        XCTAssertTrue(KeywordReader.read("I dag har vi bagt boller. Børnene hyggede sig i sandkassen.", sentAt: friday).isEmpty)
    }
}

/// Precision: only sentences that ask the parents to do something become tasks.
final class RequestGateTests: XCTestCase {
    func testRequests() {
        for s in ["Husk gummistøvler på mandag", "Medbring madpakke fredag", "I skal huske at tilmelde jeres barn senest 20/11",
                  "Børnene skal have regntøj med i morgen", "Tilmelding til julefrokost senest fredag",
                  "Svar gerne på invitationen inden torsdag", "Vi beder jer udfylde skemaet", "Forældre bedes hente kl. 14 på fredag",
                  "Vuggestuen holder lukket fredag 23/12", "Så husk navn i tøjet!", "Vi har brug for at I medbringer skiftetøj"] {
            XCTAssertTrue(KeywordReader.isRequest(s), s)
        }
    }

    func testNotRequests() {
        for s in ["I dag har vi bagt boller", "Børnene havde en dejlig dag i skoven", "Vi skal på tur til zoo på fredag",
                  "Tak for en dejlig uge", "Kan I huske at give besked?", "Hvis I har spørgsmål, så skriv endelig",
                  "Vi holder lukket i weekenden som altid", "Vi har lavet pandekager og hygget", "Rigtig god weekend til jer alle",
                  "Der er forældremøde i næste uge", "Børnene skal i skoven på tirsdag", "Vi har talt om farver og former"] {
            XCTAssertFalse(KeywordReader.isRequest(s), s)
        }
    }

    func testSplitKeepsDatesAndTimes() {
        let s = KeywordReader.sentences("Hej alle. Husk tilmelding senest d. 20. november kl. 12 i hallen. Tak!")
        XCTAssertEqual(s, ["Hej alle.", "Husk tilmelding senest d. 20. november kl. 12 i hallen.", "Tak!"])
    }

    func testQuoteMustBeInTheMessage() {
        let sentences = KeywordReader.sentences("Vi har haft en god uge. Husk gummistøvler på mandag.")
        XCTAssertEqual(KeywordReader.source(of: "Husk gummistøvler på mandag", in: sentences), "Husk gummistøvler på mandag.")
        XCTAssertNil(KeywordReader.source(of: "Medbring madpakke til turen", in: sentences))
    }

    func testClockTimeIsNotADate() {
        XCTAssertNil(KeywordReader.date(in: "hent kl. 10.11", sentAt: .now))
    }

    func testNewsletterGivesOnlyTheRealTask() {
        let text = """
            Kære forældre. Sikke en uge! Vi har været i skoven og lavet bål. Børnene var så seje.
            Næste uge skal vi bage julesmåkager. Husk at tilmelde jer julefesten senest fredag.
            God weekend!
            """
        let found = KeywordReader.read(text, sentAt: .now)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.title, "Tilmelde jer julefesten senest fredag")
    }
}
