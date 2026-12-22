import XCTest
import PDFKit
@testable import AulaPlus

/// The institution's real menu PDFs (weeks 50 and 51), read the way the app reads them.
final class MenuParserTests: XCTestCase {
    private func text(_ name: String) throws -> String {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "pdf"))
        return try XCTUnwrap(PDFDocument(url: url)?.string)
    }

    func testWeek51() throws {
        let m = try XCTUnwrap(MenuParser.parse(try text("menu-uge51")))
        XCTAssertEqual(m.week, 51)
        XCTAssertEqual(m.days.map(\.weekday), [1, 2, 3, 4, 5])
        XCTAssertEqual(m.days[0].lunch, "Korte spaghettier med græskar/peberfrugt sauce")
        XCTAssertEqual(m.days[0].lunchExtra, "Hertil brændt grønkålspesto og revet parmesan")
        XCTAssertEqual(m.days[0].afternoon, "Knækbrød med smør, ost og frugt")
        // PDFKit drops the " - " before "igen, ja!", so the remark stays in the title.
        XCTAssertTrue(m.days[1].lunch.hasPrefix("Chili con bønne med bulgur og cremefraiche"))
        XCTAssertFalse(m.days[1].lunch.contains("Vi har"))
        XCTAssertTrue(m.days[1].lunchExtra?.hasPrefix("Vi har en masse bønner") == true)
        XCTAssertEqual(m.days[2].lunch, "Kylling og selleri i kokoskarry med ris")
        XCTAssertEqual(m.days[4].lunch, "Risengrød med kanelsukker og smørklat")
        XCTAssertEqual(m.days[4].afternoon, "Rugbrød med æggesalat og frugt")
    }

    func testWeek50() throws {
        let m = try XCTUnwrap(MenuParser.parse(try text("menu-uge50")))
        XCTAssertEqual(m.week, 50)
        XCTAssertEqual(m.days.count, 5)
        XCTAssertEqual(m.days[0].lunch, "Tarteletter med høns i asparges og gule beder")
        XCTAssertEqual(m.days[3].lunch, "Bagt kulmule med blandede ovnbagte rodfrugter og persilledressing")
        XCTAssertTrue(m.days[4].lunch.hasPrefix("Snemandsnæsesuppe (Gulerodssuppe)"))
        XCTAssertEqual(m.days[4].afternoon, "Rugbrød med figenpålæg og frugt")
    }

    func testNotAMenu() {
        XCTAssertNil(MenuParser.parse("Referat fra bestyrelsesmødet. Mandag talte vi om budgettet."))
    }

    func testWeekDates() {
        XCTAssertEqual(MenuParser.year(for: 1, near: MenuParser.iso.date(from: DateComponents(year: 2026, month: 12, day: 30))!), 2027)
        let m = WeekMenu(year: 2026, week: 51, days: [], postId: 1, postTitle: "", fileName: "", fileURL: nil)
        let monday = m.date(of: 1)!
        XCTAssertEqual(MenuParser.iso.dateComponents([.month, .day], from: monday), DateComponents(month: 12, day: 14))
    }

    @MainActor func testPhotoQueries() {
        XCTAssertEqual(FoodPhotos.queries(english: "Short spaghetti with pumpkin/pepper sauce", danish: "Korte spaghettier med græskar"),
                       ["spaghetti pumpkin", "spaghetti", "korte spaghettier"])
        XCTAssertEqual(FoodPhotos.queries(english: "Chicken and celery in coconut curry with rice", danish: "Kylling og selleri")
            .prefix(2), ["chicken celery coconut curry", "chicken curry"])
        XCTAssertEqual(FoodPhotos.queries(english: "Snowman nose soup (carrot soup)", danish: "Snemandsnæsesuppe").first, "carrot soup")
        XCTAssertTrue(FoodPhotos.relevant("File:Spaghetti with tuna and pumpkin.jpg", to: "short spaghetti"))
        XCTAssertFalse(FoodPhotos.relevant("File:Shakshuka in a bowl.jpg", to: "chili con beans"))
        XCTAssertTrue(FoodPhotos.relevant("File:ChiliSinCarne.jpg", to: "chili sin carne"))
        XCTAssertFalse(FoodPhotos.relevant("File:Coffee beans.jpg", to: "chili con beans"))
    }
}
