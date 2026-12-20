import AppKit
import XCTest
import LLMUsageBarCore
@testable import LLMUsageBar

final class StatusTitleTests: XCTestCase {
    @MainActor
    func testEmptyStatesIgnoreCompactnessAndKeepAccessibleLabels() {
        let cases: [(Formatting.EmptyTitle, String)] = [
            (.loading, "Loading usage"), (.allHidden, "Usage hidden"), (.nothingSignedIn, "Not signed in")
        ]
        for (state, label) in cases {
            let original = StatusTitle.render(groups: [], compactness: 0, whenEmpty: state)
            XCTAssertFalse(original.string.isEmpty)
            XCTAssertEqual(StatusTitle.accessibilityLabel(groups: [], whenEmpty: state), label)
            for position in [0.25, 0.5, 0.75, 1] {
                let title = StatusTitle.render(groups: [], compactness: position, whenEmpty: state)
                XCTAssertEqual(title.string, original.string)
                XCTAssertEqual(title.size(), original.size())
            }
        }
    }

    @MainActor
    func testRightwardMovementOnlyNarrowsTitlesBetweenAndAcrossLandmarks() {
        let usage = StatusTitle.Group(name: "Claude", icon: ProviderIcons.claude(),
            segments: [.init(label: "5h", percent: 0), .init(label: "W", percent: 99), .init(label: "F", percent: 100)])
        let chat = StatusTitle.Group(name: "ChatGPT", icon: ProviderIcons.openAI(),
            segments: [.init(label: "5h", percent: 42), .init(label: "W", percent: 8)])
        let credits = StatusTitle.Group(name: "OpenRouter", icon: ProviderIcons.openRouter(),
            segments: [.init(text: "$12.34", severity: .normal)])
        let warning = StatusTitle.Group(name: "Claude", icon: ProviderIcons.claude(),
            segments: [.init(text: Formatting.warningGlyph, severity: .warning)])
        for groups in [[usage, chat, credits], [usage], [credits], [warning]] {
            var previous = CGFloat.infinity
            for step in 0...100 {
                let title = StatusTitle.render(groups: groups, compactness: Double(step) / 100)
                XCTAssertLessThanOrEqual(title.size().width, previous + 0.0001, "Step \(step)")
                previous = title.size().width
            }
            let widths = [0.0, 0.25, 0.5, 0.75, 1].map {
                StatusTitle.render(groups: groups, compactness: $0).size().width
            }
            for (left, right) in zip(widths, widths.dropFirst()) { XCTAssertGreaterThan(left, right) }
        }
    }

    @MainActor
    func testExtraCompactDrawsEveryWholePercentageAndReservesFullTrackFor100() throws {
        var digitImages = Set<[CGFloat]>()
        for percent in 0...100 {
            let segment = TitleSegment(label: "5h", percent: percent)
            XCTAssertEqual(segment.percent, percent)
            let title = StatusTitle.render(groups: [
                .init(name: "ChatGPT", icon: ProviderIcons.openAI(), segments: [segment])
            ], compactness: 1)
            XCTAssertLessThanOrEqual(title.size().height, 22)
            let column = try XCTUnwrap(title.attribute(.attachment, at: title.length - 1,
                                                      effectiveRange: nil) as? NSTextAttachment)
            let digits = String(percent) as NSString
            let digitWidth = digits.size(withAttributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold, width: .condensed)
            ]).width
            XCTAssertGreaterThanOrEqual(column.bounds.width, digitWidth)

            // Render at 1x so the track and each distinct number must survive pixel rounding.
            let image = try XCTUnwrap(column.image)
            let width = Int(image.size.width)
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width,
                pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            image.draw(at: .zero, from: .zero, operation: .copy, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()

            func alphaRow(_ y: Int) -> [CGFloat] {
                (0..<width).map { bitmap.colorAt(x: $0, y: y)?.alphaComponent ?? 0 }
            }
            let track = alphaRow(19)
            XCTAssertTrue(track.allSatisfy { $0 > 0 }, "Missing track at \(percent)%")
            XCTAssertEqual(track[0] > 0.5, percent > 0, "Start at \(percent)%")
            XCTAssertEqual(track[width - 1] > 0.5, percent == 100, "End at \(percent)%")
            // Ignore the label, meter and severity color when comparing the digit shapes.
            digitImages.insert((8...16).flatMap(alphaRow))
        }
        XCTAssertEqual(digitImages.count, 101)
    }

    @MainActor
    func testEveryWholePercentFitsAlongsideItsLabel() throws {
        for percent in 0...100 {
            let label = percent == 0 ? "365d" : "5h"
            let segment = TitleSegment(label: label, percent: percent)
            XCTAssertEqual(segment.value, "\(percent)%")
            let title = StatusTitle.render(groups: [
                .init(name: "ChatGPT", icon: ProviderIcons.openAI(), segments: [segment])
            ], compactness: 0.5)
            let column = try XCTUnwrap(title.attribute(.attachment, at: title.length - 1,
                                                      effectiveRange: nil) as? NSTextAttachment)
            let labelWidth = (label as NSString).size(withAttributes: [
                .font: NSFont.systemFont(ofSize: 9, weight: .medium)
            ]).width
            let valueWidth = (segment.value as NSString).size(withAttributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium, width: .condensed)
            ]).width
            XCTAssertGreaterThanOrEqual(column.bounds.width, max(labelWidth, valueWidth))
            XCTAssertLessThanOrEqual(title.size().height, 22)
        }
    }

    @MainActor
    func testFiveFullWindowsAndCreditsStayCompact() {
        let full = ["5h", "W", "F"].map { TitleSegment(label: $0, percent: 100) }
        let title = StatusTitle.render(groups: [
            .init(name: "Claude", icon: ProviderIcons.claude(), segments: full),
            .init(name: "ChatGPT", icon: ProviderIcons.openAI(), segments: Array(full.prefix(2))),
            .init(name: "OpenRouter", icon: ProviderIcons.openRouter(),
                  segments: [.init(text: "$12.34", severity: .normal)])
        ], compactness: 0.5)
        // The previous single line was ~399 pt. Leave room for system font variation.
        XCTAssertLessThan(title.size().width, 260)
        XCTAssertLessThanOrEqual(title.size().height, 22)
    }

    @MainActor
    func testAllProvidersRemainVisibleWithWarningsAndFullBalance() {
        let now = Date()
        let claude = ClaudeUsageSnapshot(buckets: [
            .init(kind: .session, percent: 0, resetsAt: nil),
            .init(kind: .weeklyAll, percent: 100, resetsAt: nil),
            .init(kind: .weeklyScoped(model: "Fable"), percent: 9, resetsAt: nil)
        ], fetchedAt: now)
        let chat = ChatGPTUsageSnapshot(windows: [
            .init(usedPercent: 99, windowSeconds: 18000, resetsAt: nil),
            .init(usedPercent: 50, windowSeconds: 604800, resetsAt: nil)
        ], planType: nil, fetchedAt: now)
        let credits = OpenRouterCreditsSnapshot(totalCredits: 1234.56, totalUsage: 0, fetchedAt: now)
        let groups: [StatusTitle.Group] = [
            .init(name: "Claude", icon: ProviderIcons.claude(),
                  segments: Formatting.claudeTitleSegments(for: .failed(.offline, last: claude))),
            .init(name: "ChatGPT", icon: ProviderIcons.openAI(),
                  segments: Formatting.chatGPTTitleSegments(for: .loaded(chat))),
            .init(name: "OpenRouter", icon: ProviderIcons.openRouter(),
                  segments: Formatting.openRouterTitleSegments(for: .loaded(credits), includeShortLabel: false))
        ]
        for layout in [Preferences.Landmark.compact, .extraCompact] {
            let title = StatusTitle.render(groups: groups, compactness: layout.position)
            XCTAssertEqual(title.string.filter { $0 == "\u{FFFC}" }.count, 8) // 3 logos + 5 readings
            XCTAssertTrue(title.string.contains(Formatting.warningGlyph))
            XCTAssertTrue(title.string.contains("$1234.56"))
        }
        let expanded = StatusTitle.render(groups: groups, compactness: 0)
        XCTAssertTrue(expanded.string.contains("5h 0% · W 100% · F 9% · ⚠︎"))
        XCTAssertTrue(expanded.string.contains("5h 99% · W 50%"))
        XCTAssertTrue(expanded.string.contains("$1234.56"))
        XCTAssertEqual(StatusTitle.accessibilityLabel(groups: groups, whenEmpty: .loading),
                       "Claude, 5h 0%, W 100%, F 9%, Refresh failed. ChatGPT, 5h 99%, W 50%. OpenRouter, $1234.56")
    }
}
