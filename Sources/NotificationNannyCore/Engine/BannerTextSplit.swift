import Foundation

/// Title and body from a banner's text when Accessibility labels neither.
package enum BannerTextSplit {
    /// The first line is the title; a single line splits at its last comma.
    package static func heuristic(_ content: String) -> (String, String) {
        let lines = content.components(separatedBy: "\n").filter { !$0.isEmpty }
        if lines.count > 1 {
            return (lines.first ?? content, lines.dropFirst().joined(separator: "\n"))
        }
        let singleLine = lines.first ?? content
        if let lastComma = singleLine.range(of: ", ", options: .backwards) {
            return (String(singleLine[singleLine.startIndex..<lastComma.lowerBound]),
                    String(singleLine[lastComma.upperBound...]))
        }
        return (singleLine, "")
    }
}
