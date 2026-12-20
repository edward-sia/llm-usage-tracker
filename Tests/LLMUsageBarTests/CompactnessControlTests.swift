import AppKit
import XCTest
@testable import LLMUsageBar

final class CompactnessControlTests: XCTestCase {
    @MainActor
    func testCompactnessRestoresOldLayoutsAndPersistsFractionalPositions() throws {
        let suite = "StatusTitleTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        preferences.showClaudeUsage = false
        preferences.refreshInterval = 300
        XCTAssertEqual(preferences.compactness, 0)
        XCTAssertEqual(Preferences.Landmark.allCases.map(\.title), ["Normal", "Compact", "Extra Compact"])
        for (key, position) in [("expanded", 0.0), ("unknown", 0), ("compact", 0.5), ("extraCompact", 1)] {
            defaults.set(key, forKey: "menuBarLayout")
            XCTAssertEqual(preferences.compactness, position)
        }
        for value in [0, 0.2176, 0.5, 0.7953, 1, 0.49] {
            preferences.compactness = value
            let restored = Preferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
            XCTAssertEqual(restored.compactness, value)
            XCTAssertFalse(restored.showClaudeUsage)
            XCTAssertEqual(restored.refreshInterval, 300)
        }
        XCTAssertEqual(defaults.string(forKey: "menuBarLayout"), "extraCompact")
        preferences.compactness = -1
        XCTAssertEqual(preferences.compactness, 0)
        preferences.compactness = 2
        XCTAssertEqual(preferences.compactness, 1)
        preferences.compactness = .nan
        XCTAssertEqual(preferences.compactness, 0)
    }

    @MainActor
    func testSliderActionsAndKeyboardAdjustments() throws {
        var updates: [Double] = []
        let control = CompactnessControl(position: 0.5) { updates.append($0) }
        let slider = control.slider
        XCTAssertEqual(slider.numberOfTickMarks, 3)
        XCTAssertFalse(slider.allowsTickMarkValuesOnly)
        XCTAssertTrue(slider.isContinuous)
        XCTAssertEqual(slider.accessibilityLabel(), "Compactness")
        XCTAssertEqual(slider.doubleValue, 0.5)
        XCTAssertEqual(CompactnessControl.snapped(0.01), 0)
        XCTAssertEqual(CompactnessControl.snapped(0.495), 0.5)
        XCTAssertEqual(CompactnessControl.snapped(0.99), 1)
        XCTAssertEqual(CompactnessControl.snapped(0.73), 0.73)

        slider.doubleValue = 0.72
        XCTAssertTrue(slider.sendAction(slider.action, to: slider.target))
        for (code, flags) in [(124, NSEvent.ModifierFlags()), (123, .option)] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: 0, windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: UInt16(code)))
            slider.keyDown(with: event)
        }
        XCTAssertTrue(slider.accessibilityPerformIncrement())
        XCTAssertTrue(slider.accessibilityPerformDecrement())
        XCTAssertEqual(updates, [0.72, 0.77, 0.76, 0.81, 0.76])
        slider.doubleValue = 0.48
        XCTAssertTrue(slider.accessibilityPerformIncrement())
        XCTAssertEqual(updates.last, 0.5)
    }

    @MainActor
    func testNativeSliderCellTracksInBothDirectionsAndKeepsIntermediateValues() throws {
        var updates: [Double] = []
        let control = CompactnessControl(position: 0.5) { updates.append($0) }
        let slider = control.slider
        let cell = try XCTUnwrap(slider.cell as? NSSliderCell)
        let middle = NSPoint(x: slider.bounds.midX, y: slider.bounds.midY)
        let right = NSPoint(x: middle.x + 45, y: middle.y)
        let left = NSPoint(x: middle.x - 35, y: middle.y)
        XCTAssertTrue(cell.startTracking(at: middle, in: slider))
        XCTAssertTrue(cell.continueTracking(last: middle, current: right, in: slider))
        XCTAssertTrue(slider.sendAction(slider.action, to: slider.target))
        XCTAssertTrue(cell.continueTracking(last: right, current: left, in: slider))
        XCTAssertTrue(slider.sendAction(slider.action, to: slider.target))
        cell.stopTracking(last: right, current: left, in: slider, mouseIsUp: true)
        let first = try XCTUnwrap(updates.first)
        let last = try XCTUnwrap(updates.last)
        XCTAssertTrue(first > 0.5 && first < 1)
        XCTAssertTrue(last > 0 && last < 0.5)
    }
}
