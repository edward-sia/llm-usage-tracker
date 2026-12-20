import AppKit

/// A menu view owns its controls so handling the slider never selects a menu command.
@MainActor
final class CompactnessControl: NSView {
    let slider = CompactnessSlider()
    private let valueLabel = NSTextField(labelWithString: "")
    private let onChange: (Double) -> Void

    init(position: Double, onChange: @escaping (Double) -> Void) {
        self.onChange = onChange
        super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 74))
        autoresizingMask = [.width]
        addHeader()
        configureSlider()
        addLandmarkLabels()
        displayPosition(position)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func addHeader() {
        let title = NSTextField(labelWithString: "Compactness")
        title.frame = NSRect(x: 17, y: 49, width: 120, height: 19)
        title.font = .menuFont(ofSize: 0)
        addSubview(title)

        valueLabel.frame = NSRect(x: 153, y: 49, width: 130, height: 18)
        valueLabel.autoresizingMask = [.minXMargin]
        valueLabel.alignment = .right
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.font = .systemFont(ofSize: 11, weight: .medium)
        valueLabel.setAccessibilityElement(false)
        addSubview(valueLabel)
    }

    private func configureSlider() {
        slider.frame = NSRect(x: 15, y: 22, width: 270, height: 27)
        slider.autoresizingMask = [.width]
        slider.userInterfaceLayoutDirection = .leftToRight
        slider.minValue = 0
        slider.maxValue = 1
        slider.isContinuous = true
        slider.numberOfTickMarks = Preferences.Landmark.allCases.count
        slider.allowsTickMarkValuesOnly = false
        slider.target = self
        slider.action = #selector(changed)
        slider.setAccessibilityLabel("Compactness")
        slider.setAccessibilityHelp("Move right for a narrower title. Use left and right arrows, or Option with an arrow for fine adjustments.")
        addSubview(slider)
    }

    private func addLandmarkLabels() {
        for landmark in Preferences.Landmark.allCases {
            let label = NSTextField(labelWithString: landmark.title)
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.frame = NSRect(x: 17 + landmark.position * 176, y: 5, width: 90, height: 16)
            switch landmark {
            case .normal:
                label.alignment = .left
            case .compact:
                label.alignment = .center
                label.autoresizingMask = [.minXMargin, .maxXMargin]
            case .extraCompact:
                label.alignment = .right
                label.autoresizingMask = [.minXMargin]
            }
            addSubview(label)
        }
    }

    private func displayPosition(_ position: Double) {
        slider.doubleValue = position
        let landmark = Preferences.Landmark.allCases.first { $0.position == position }
        let description = landmark?.title ?? position.formatted(.percent.precision(.fractionLength(0...1)))
        valueLabel.stringValue = description
        slider.setAccessibilityValueDescription(description)
    }

    @objc private func changed() {
        let position = slider.isDragging ? Self.snapped(slider.doubleValue) : slider.doubleValue
        displayPosition(position)
        onChange(position)
    }

    /// A few points of attraction on a typical menu. Fine keyboard steps bypass it.
    static func snapped(_ position: Double) -> Double {
        Preferences.Landmark.allCases.first { abs($0.position - position) < 0.015 }?.position ?? position
    }
}

@MainActor
final class CompactnessSlider: NSSlider {
    private(set) var isDragging = false
    var onDragEnd: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        isDragging = true
        super.mouseDown(with: event)
        isDragging = false
        onDragEnd?()
    }

    private static let leftArrow: UInt16 = 123
    private static let rightArrow: UInt16 = 124

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control]).isEmpty,
              event.keyCode == Self.leftArrow || event.keyCode == Self.rightArrow else {
            super.keyDown(with: event)
            return
        }
        let step = event.modifierFlags.contains(.option) ? 0.01 : 0.05
        adjust(by: event.keyCode == Self.rightArrow ? step : -step)
    }

    override func accessibilityPerformIncrement() -> Bool { adjust(by: 0.05) }
    override func accessibilityPerformDecrement() -> Bool { adjust(by: -0.05) }

    @discardableResult
    private func adjust(by delta: Double) -> Bool {
        var next = Preferences.boundedCompactness(((doubleValue + delta) * 100).rounded() / 100)
        // Let the keyboard reach Compact even after a drag to an off-grid position.
        let middle = Preferences.Landmark.compact.position
        if (doubleValue < middle && next > middle) || (doubleValue > middle && next < middle) {
            next = middle
        }
        guard next != doubleValue else { return false }
        doubleValue = next
        return sendAction(action, to: target)
    }
}
