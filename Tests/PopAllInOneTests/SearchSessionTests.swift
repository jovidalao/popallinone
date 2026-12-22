import XCTest
import SwiftUI
@testable import PopAllInOneCore

final class SearchSessionTests: XCTestCase {
    @MainActor func testNavigationSkipsNonWebLinksAndEditingResetsSelection() async {
        let session = SearchSession(query: "  Swift ", engine: SearchEngineConfig.defaultAPIEngines[0])
        await session.submit { query, engine in
            SearchAPIResponse(query: query, providerName: engine.name, items:
                ["file:///tmp/test", "https://example.org", "javascript:void(0)", "http://example.com"].map {
                    SearchResultItem(title: "Result", url: $0, snippet: "")
                })
        }?.value
        XCTAssertEqual(session.response?.query, "Swift")
        XCTAssertNil(session.selectedURL)
        session.move(1)
        XCTAssertEqual(session.selectedURL?.host, "example.org")
        session.move(1)
        session.move(1)
        XCTAssertEqual(session.selected, 3)
        session.move(-1)
        XCTAssertEqual(session.selected, 1)
        session.query = "  "
        XCTAssertNil(session.selected)
        XCTAssertNil(session.submit())
    }

    @MainActor func testNewRequestWinsEvenIfOldProviderIgnoresCancellation() async {
        let engines = SearchEngineConfig.defaultAPIEngines
        let session = SearchSession(query: "first", engine: engines[0])
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let old = session.submit { query, engine in
            continuation.yield(())
            try? await Task.sleep(for: .seconds(5))
            return SearchAPIResponse(query: query, providerName: engine.name, items: [])
        }
        for await _ in stream { break }
        session.query = "second"
        await session.submit(using: engines[1]) { query, engine in
            SearchAPIResponse(query: query, providerName: engine.name, summaryAnswer: "Answer", items: [])
        }?.value
        await old?.value
        XCTAssertEqual(session.response?.query, "second")
        XCTAssertEqual(session.response?.providerName, engines[1].name)
        XCTAssertEqual(session.response?.summaryAnswer, "Answer")
        session.move(1)
        XCTAssertNil(session.selectedURL)
    }

    @MainActor func testNativePanelFitsLongResults() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = AppSettings(customDirectory: directory)
        var engines = Array(SearchEngineConfig.defaultAPIEngines.prefix(2))
        for i in engines.indices {
            engines[i].isEnabled = true
            engines[i].requiresAPIKey = false
        }
        settings.searchEngines = engines
        let session = SearchSession(query: "SwiftUI", engine: engines[1])
        await session.submit { query, engine in
            SearchAPIResponse(query: query, providerName: engine.name,
                              summaryAnswer: "SwiftUI lets you build interfaces for Apple platforms using Swift.",
                              items: (0..<20).map { i in
                SearchResultItem(title: i == 0 ? "SwiftUI — Apple Developer" : "SwiftUI Tutorials",
                                 url: "https://developer.apple.com/tutorials/\(i)",
                                 snippet: String(repeating: "Learn how to build apps with SwiftUI. ", count: i == 0 ? 1 : 8))
            })
        }?.value
        func panel(_ width: CGFloat, _ height: CGFloat) -> SearchResultsPanel {
            SearchResultsPanel(session: session, settings: settings, available: CGSize(width: width, height: height),
                               open: { _ in }, close: {})
        }
        let compact = NSHostingView(rootView: panel(640, 480)).fittingSize
        XCTAssertEqual(compact.width, 620, accuracy: 1)
        XCTAssertEqual(compact.height, 456, accuracy: 1)
        let view = panel(1456, 949)
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        XCTAssertEqual(size.width, 680, accuracy: 1)
        XCTAssertEqual(size.height, 600, accuracy: 1)
        let window = FloatingTransientPanel(contentRect: CGRect(origin: .zero, size: size))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        session.move(1)
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(session.selected, 0)
        XCTAssertEqual(host.fittingSize.height, size.height, accuracy: 1)
        if let path = ProcessInfo.processInfo.environment["POP_RENDER_SNAPSHOTS"],
           let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to:
                URL(fileURLWithPath: path).appendingPathComponent("SearchPanel.png"))
        }
    }
}
