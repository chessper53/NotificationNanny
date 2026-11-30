import Dispatch
import Foundation
import Testing
@testable import NotificationNannyCore

@Suite("Performance benchmarks")
struct PerformanceTests {
    nonisolated static let outputPath = ProcessInfo.processInfo.environment["NN_PERFORMANCE_REPORT"]

    private struct Measurement: Codable {
        let name: String
        let size: Int
        let iterations: Int
        let samples: Int
        let medianMicroseconds: Double
        let minimumMicroseconds: Double
        let maximumMicroseconds: Double
        let checksum: Int
    }

    private struct Report: Codable {
        let operatingSystem: String
        let processors: Int
        let configuration: String
        let measurements: [Measurement]
    }

    @Test(.enabled(if: outputPath != nil))
    func measureNotificationProcessing() throws {
        #if DEBUG
        Issue.record("Run performance benchmarks with swift test -c release")
        return
        #else
        var results: [Measurement] = []
        for size in [32, 256] {
            let ids = (0..<size).map { "notification-\($0)" }
            let seen = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($0.element, Double(($0.offset * 17) % size)) })
            let ordered = PileOrder.arrange(ids, firstSeen: seen, newestAtBottom: false)
            #expect(ordered.count == size)
            #expect(Set(ordered) == Set(ids))
            results.append(measure("Pile ordering", size: size) { iteration in
                consume(PileOrder.arrange(ids, firstSeen: seen, newestAtBottom: iteration.isMultiple(of: 2)))
            })
        }
        for size in [32, 128] {
            let previous = (0..<size).map { "notification-\($0)" }
            let leaving = Set(previous.enumerated().filter { $0.offset.isMultiple(of: 4) }.map(\.element))
            let current = previous.filter { !leaving.contains($0) }
            #expect(PileOrder.merge(current: current, previous: previous, leaving: leaving) == previous)
            results.append(measure("Leaving pile merge", size: size) { _ in
                consume(PileOrder.merge(current: current, previous: previous, leaving: leaving))
            })
        }
        for size in [100, 1000] {
            var entries: [NCListEntry] = [.heading("Notification Center"), .button]
            for index in 0..<size {
                let app = "App \(index / 10)"
                if index.isMultiple(of: 10) { entries.append(.heading(app)) }
                entries.append(.row(NCPanelRow(id: "row-\(index)", appName: app, title: "Message \(index)",
                                              subtitle: "", body: "Benchmark fixture", isStack: false)))
            }
            let snapshot = NCPanelSnapshot.build(from: entries)
            let reduced = NCPanelSnapshot.build(from: Array(entries.dropLast()))
            #expect(snapshot.rowCount == size)
            #expect(snapshot.sections.flatMap(\.groups).count == size / 10)
            #expect(snapshot.drops(in: reduced))
            results.append(measure("Panel build layout and removal detection", size: size) { _ in
                let next = NCPanelSnapshot.build(from: entries)
                return consume(next.layout) + (next.drops(in: reduced) ? 1 : 0)
            })
        }
        let report = Report(operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
                            processors: ProcessInfo.processInfo.processorCount,
                            configuration: "release", measurements: results)
        let url = URL(fileURLWithPath: try #require(Self.outputPath))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(report).write(to: url)
        let rows = results.map { value in
            "| \(value.name) | \(value.size) | \(String(format: "%.2f", value.medianMicroseconds)) | \(String(format: "%.2f", value.minimumMicroseconds)) | \(String(format: "%.2f", value.maximumMicroseconds)) |"
        }
        let markdown = """
        ## Performance Tests

        Optimized build. Ten warmups, nine samples of fifty operations per workload.
        Timings are microseconds per operation. Results are informational; compare runs
        on equivalent hardware and toolchains before drawing a regression conclusion.
        Fixture construction and correctness assertions are outside timed regions.
        Each measurement includes consuming the result to keep the work observable.

        | Workload | Items | Median µs | Minimum µs | Maximum µs |
        | --- | --- | --- | --- | --- |
        \(rows.joined(separator: "\n"))

        """
        try markdown.write(to: url.deletingPathExtension().appendingPathExtension("md"), atomically: true, encoding: .utf8)
        #endif
    }

    @inline(never)
    private func consume(_ values: [String]) -> Int {
        values.reduce(0) { $0 &+ $1.utf8.count }
    }

    private func measure(_ name: String, size: Int, operation: (Int) -> Int) -> Measurement {
        var checksum = 0
        for index in 0..<10 { checksum &+= operation(index) }
        var timings: [Double] = []
        for sample in 0..<9 {
            let start = DispatchTime.now().uptimeNanoseconds
            for iteration in 0..<50 { checksum &+= operation(sample * 50 + iteration) }
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            timings.append(Double(elapsed) / 50 / 1000)
        }
        timings.sort()
        return Measurement(name: name, size: size, iterations: 50, samples: timings.count,
                           medianMicroseconds: timings[timings.count / 2], minimumMicroseconds: timings[0],
                           maximumMicroseconds: timings[timings.count - 1], checksum: checksum)
    }
}
