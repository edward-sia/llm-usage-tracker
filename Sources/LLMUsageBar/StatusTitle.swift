import AppKit
import LLMUsageBarCore

/// Builds a status item title from visible readings without consulting pollers or preferences.
@MainActor
enum StatusTitle {
    /// One title group: a provider's logo followed by its segments.
    struct Group {
        let name: String
        let icon: NSImage
        let segments: [TitleSegment]

        var accessibilityLabel: String {
            let readings = segments.map { $0.text == Formatting.warningGlyph ? "Refresh failed" : $0.text }
            return ([name] + readings).joined(separator: ", ")
        }
    }

    static func accessibilityLabel(groups: [Group], whenEmpty: Formatting.EmptyTitle) -> String {
        if !groups.isEmpty { return groups.map(\.accessibilityLabel).joined(separator: ". ") }
        switch whenEmpty {
        case .allHidden: return "Usage hidden"
        case .loading: return "Loading usage"
        case .nothingSignedIn: return "Not signed in"
        }
    }

    static func render(groups: [Group], compactness: Double,
                       whenEmpty: Formatting.EmptyTitle = .loading) -> NSAttributedString {
        guard !groups.isEmpty else { return placeholder(whenEmpty) }
        let layout = Layout(position: Preferences.boundedCompactness(compactness))
        let result = NSMutableAttributedString()
        for group in groups {
            if result.length > 0 {
                result.append(NSAttributedString(string: "  ", attributes: [.font: layout.font]))
            }
            result.append(attachmentString(for: group.icon, font: layout.font, side: layout.iconSide))
            result.append(NSAttributedString(string: layout.iconGap, attributes: [.font: layout.font]))
            for (index, segment) in group.segments.enumerated() {
                if index > 0 { result.append(layout.separator) }
                result.append(reading(segment, layout: layout))
            }
        }
        return result
    }

    /// Each half tightens its own layout. At the midpoint the text stacks,
    /// and only the right endpoint trades the percent signs for meters.
    @MainActor
    private struct Layout {
        let stacked: Bool
        let meters: Bool
        let inlineProgress: Double
        let stackedProgress: Double
        let font: NSFont
        let separator: NSAttributedString

        var iconSide: CGFloat { meters ? 12 : ProviderIcons.pointSize - 0.25 * stackedProgress }
        var iconGap: String { meters ? " " : "\u{2009}" }

        init(position: Double) {
            stacked = position >= 0.5
            meters = position == 1
            inlineProgress = min(1, position * 2)
            stackedProgress = max(0, position * 2 - 1)

            let spacing: Double
            if meters {
                font = .systemFont(ofSize: 12, weight: .medium, width: .condensed)
                spacing = 0
            } else {
                let size = NSFont.systemFontSize - (NSFont.systemFontSize - 12) * fontStep(inlineProgress)
                font = .monospacedDigitSystemFont(ofSize: size, weight: .regular)
                spacing = stacked ? -0.75 * stackedProgress : -inlineProgress
            }
            separator = NSAttributedString(string: stacked ? " " : Formatting.separator, attributes: [
                .font: font, .foregroundColor: NSColor.secondaryLabelColor, .kern: spacing
            ])
        }
    }

    // Finer optical size changes can make a smaller font slightly wider.
    // Step the font in eighths while adjusting the spacing continuously.
    private static func fontStep(_ progress: Double) -> Double {
        floor(progress * 8) / 8
    }

    private static func reading(_ segment: TitleSegment, layout: Layout) -> NSAttributedString {
        let color = color(for: segment.severity)
        if layout.stacked, let label = segment.label, let percent = segment.percent {
            let column = usageColumn(label: label, percent: percent, color: color, layout: layout)
            return attachmentString(for: column, font: layout.font)
        }

        var attributes: [NSAttributedString.Key: Any] = [.font: layout.font, .foregroundColor: color]
        if segment.label != nil && layout.inlineProgress > 0 {
            attributes[.kern] = -0.35 * layout.inlineProgress
        } else if layout.stackedProgress > 0 && !layout.meters && segment.text != Formatting.warningGlyph {
            attributes[.kern] = -0.5 * layout.stackedProgress
        }
        return NSAttributedString(string: segment.text, attributes: attributes)
    }

    private static func placeholder(_ state: Formatting.EmptyTitle) -> NSAttributedString {
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        switch state {
        case .allHidden:
            // Keep a clickable target so the user can show providers again.
            if let gauge = ProviderIcons.hiddenPlaceholder() {
                return attachmentString(for: gauge, font: font)
            }
            return NSAttributedString(string: "–", attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        case .loading:
            return NSAttributedString(string: "…", attributes: [.font: font, .foregroundColor: NSColor.labelColor])
        case .nothingSignedIn:
            return NSAttributedString(string: "\(Formatting.warningGlyph) not signed in",
                                      attributes: [.font: font, .foregroundColor: color(for: .warning)])
        }
    }

    /// Fit both lines inside the 22-point menu bar. Measure each column independently
    /// so a long window label or three-digit percentage never needs truncation.
    private static func usageColumn(label: String, percent: Int, color: NSColor, layout: Layout) -> NSImage {
        let meter = layout.meters
        let labelFont = NSFont.systemFont(ofSize: 9, weight: .medium)
        let valueFont = NSFont.systemFont(ofSize: 12 - fontStep(layout.stackedProgress),
                                          weight: meter ? .semibold : .medium, width: .condensed)
        let value = meter ? String(percent) : "\(percent)%"
        let top = NSAttributedString(string: label, attributes: [.font: labelFont, .foregroundColor: NSColor.labelColor])
        let bottom = NSAttributedString(string: value, attributes: [.font: valueFont, .foregroundColor: color])
        let topWidth = top.size().width
        let bottomWidth = bottom.size().width
        let width = ceil(max(topWidth, bottomWidth, meter ? 12 : 0))
        // As with ProviderIcons, resolve dynamic colors in the current drawing appearance.
        return NSImage(size: NSSize(width: width, height: 20), flipped: false) { rect in
            // Extra Compact raises the digits to leave room for the track under the baseline.
            top.draw(at: NSPoint(x: rect.midX - topWidth / 2, y: (meter ? 13 : 12) + labelFont.descender))
            bottom.draw(at: NSPoint(x: rect.midX - bottomWidth / 2, y: (meter ? 3.5 : 1) + valueFont.descender))
            if meter { drawMeter(in: rect, percent: percent, color: color) }
            return true
        }
    }

    nonisolated private static func drawMeter(in rect: NSRect, percent: Int, color: NSColor) {
        let track = NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: 1.5)
        NSColor.labelColor.withAlphaComponent(0.19).setFill()
        NSBezierPath(roundedRect: track, xRadius: 0.75, yRadius: 0.75).fill()
        guard percent > 0 else { return }

        // Reserve a visible gap until 100%, even on a 1x display.
        var fill = track
        if percent < 100 {
            fill.size.width = min(track.width - 1, max(1, track.width * CGFloat(percent) / 100))
        }
        color.setFill()
        NSBezierPath(roundedRect: fill, xRadius: 0.75, yRadius: 0.75).fill()
    }

    /// Center both logos and stacked readings on the text's cap height.
    private static func attachmentString(for icon: NSImage, font: NSFont, side: CGFloat? = nil) -> NSAttributedString {
        let attachment = NSTextAttachment()
        attachment.image = icon
        let size = side.map { NSSize(width: $0, height: $0) } ?? icon.size
        attachment.bounds = CGRect(origin: CGPoint(x: 0, y: (font.capHeight - size.height) / 2), size: size)
        return NSAttributedString(attachment: attachment)
    }

    private static func color(for severity: Severity) -> NSColor {
        switch severity {
        case .normal: return .labelColor
        case .warning: return .systemOrange
        case .critical: return .systemRed
        }
    }
}
