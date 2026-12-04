import XCTest
@testable import AulaPlus

/// Aula keeps drop-off/pick-up per weekday for every week; the page shows Monday–Friday with the next date.
final class WeekdayPlanTests: XCTestCase {
    private let cal = Calendar.week
    private func day(_ s: String) -> Date {
        let p = s.split(separator: "-").map { Int($0)! }
        return cal.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))!
    }
    private func plan(_ d: String, _ entry: String, repeats: Bool, vacation: Bool = false) -> DayPlan {
        DayPlan(templateId: 1, childId: 7, date: day(d), entry: entry, exit: "16:00", kind: .pickedUpBy,
                exitWith: nil, comment: nil, isOnVacation: vacation, repeats: repeats)
    }

    func testPastWeekdaysMoveToNextWeekAndKeepWeeklyTimes() {
        // Wednesday 2 Dec 2026: Monday and Tuesday are next week.
        let plans = [plan("2026-11-30", "08:00", repeats: true), plan("2026-12-07", "08:00", repeats: true),
                     plan("2026-12-02", "07:30", repeats: true)]
        let week = WeekdayPlan.week(plans, childId: 7, today: day("2026-12-02"))
        XCTAssertEqual(week.count, 5)
        XCTAssertEqual(week[0].next, day("2026-12-07"))
        XCTAssertEqual(week[0].plan?.entry, "08:00")
        XCTAssertEqual(week[2].next, day("2026-12-02"))
        XCTAssertEqual(week[2].plan?.entry, "07:30")
        XCTAssertNil(week[4].plan)
    }

    func testOneOffDayShowsAsException() {
        let plans = [plan("2026-12-04", "08:00", repeats: true), plan("2026-12-11", "09:00", repeats: false),
                     plan("2026-12-11", "08:00", repeats: true)]
        let week = WeekdayPlan.week(plans, childId: 7, today: day("2026-12-02"))
        XCTAssertEqual(week[4].plan?.entry, "08:00")
        XCTAssertEqual(week[4].exception?.entry, "09:00")
    }
}
