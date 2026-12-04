import XCTest
@testable import AulaPlus

/// Singletons that the app touches at start must not re-enter their own initializers (that crashed build 38).
@MainActor
final class StartupTests: XCTestCase {
    func testSharedObjectsInitialiseAndWriteWidgetSnapshot() {
        _ = ParentTaskFinder.shared
        _ = ThemeStore.shared
        _ = DataStore.shared
        WidgetWriter.update()
        XCTAssertNotNil(ParentTaskFinder.shared.open)
    }

    /// Build 50 crashed on start when the saved tasks were from an older reader version.
    func testOldTaskFileLoadsWithoutCrash() throws {
        let task = ParentTask(id: "t123456-1", title: "Medbring madpakke", due: nil, source: .thread("123456"),
                              sourceTitle: "Tur", sourceDate: .now, byAI: false)
        let json: [String: Any] = [
            "tasks": [try JSONSerialization.jsonObject(with: JSONEncoder().encode(task))],
            "read": ["t123456": 1], "done": [], "aiVersion": 1,
        ]
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(Demo.isOn ? "parent-tasks-demo.json" : "parent-tasks.json")
        try JSONSerialization.data(withJSONObject: json).write(to: file)
        ParentTaskFinder.shared.reload()
        XCTAssertTrue(ParentTaskFinder.shared.tasks.isEmpty)
    }
}
