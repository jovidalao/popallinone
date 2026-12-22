import XCTest

/// Text and icon sizes come from one scale (DEVELOPMENT.md「字号与图标阶梯」). Without this guard,
/// half-point sizes (10.5, 11.5, 12.5…) creep back in and neighbouring roles stop looking different.
final class TypeScaleTests: XCTestCase {
    static let scale: Set<Double> = [10, 11, 12, 13, 14, 15, 16, 17, 20, 22, 26, 32]

    func testFontAndIconSizesStayOnTheScale() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources")
        let trigger = try NSRegularExpression(pattern: #"\.system\(size:|PopIconView\(|kubai:"#)
        // The size argument up to its comma or closing paren; numbers below 8 are offsets (`size - 1`).
        let sizeArg = try NSRegularExpression(pattern: #"size:\s*([^,)]*)"#)
        let number = try NSRegularExpression(pattern: #"(?<![\w.])\d+(?:\.\d+)?(?![\w.])"#)

        var offenders: [String] = []
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertFalse(files.isEmpty, "Sources not found at \(sources.path)")
        for file in files {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() {
                let ns = line as NSString
                guard trigger.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) != nil else { continue }
                for arg in sizeArg.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                    let segment = ns.substring(with: arg.range(at: 1))
                    for n in number.matches(in: segment, range: NSRange(location: 0, length: (segment as NSString).length)) {
                        let value = Double((segment as NSString).substring(with: n.range)) ?? 0
                        if value >= 8, !Self.scale.contains(value) {
                            offenders.append("\(file.lastPathComponent):\(index + 1): \(value)")
                        }
                    }
                }
            }
        }
        XCTAssert(offenders.isEmpty, "Off-scale sizes; use one of \(Self.scale.sorted().map { Int($0) }):\n" + offenders.joined(separator: "\n"))
    }
}
