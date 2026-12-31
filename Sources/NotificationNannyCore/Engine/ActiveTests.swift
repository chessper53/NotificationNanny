import Foundation

/// Test notifications on screen, each found by the title it was posted with and placed by the
/// group it was sent for. Any number can be up at once, so test buttons can be clicked in a row.
struct ActiveTests {
    struct Test: Equatable {
        let title: String
        /// The group the test was sent for; nil for All apps.
        let group: UUID?
    }

    private(set) var tests: [Test] = []

    var isEmpty: Bool { tests.isEmpty }

    /// Adds a test, replacing one with the same title.
    mutating func add(title: String, group: UUID?) {
        tests.removeAll { $0.title == title }
        tests.append(Test(title: title, group: group))
    }

    mutating func remove(title: String) {
        tests.removeAll { $0.title == title }
    }

    func test(titled title: String) -> Test? {
        tests.first { $0.title == title }
    }

    /// The newest test whose title the banner's text contains.
    func test(matching description: String?) -> Test? {
        guard let description else { return nil }
        return tests.last { !$0.title.isEmpty && description.contains($0.title) }
    }
}
