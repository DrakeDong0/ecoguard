import AppKit

public final class PauseDurationControl: NSView {
    public var onChange: ((Int) -> Void)?
    private let valueLabel = text("", bold: true)
    private let slider = NSSlider(value: 1, minValue: 1, maxValue: 30, target: nil, action: nil)

    public var minutes: Int {
        get { slider.integerValue }
        set {
            slider.integerValue = min(30, max(1, newValue))
            updateLabel()
        }
    }

    public init(minutes: Int = 1) {
        super.init(frame: NSRect(x: 0, y: 0, width: 340, height: 70))
        slider.numberOfTickMarks = 30
        slider.allowsTickMarkValuesOnly = true
        slider.isContinuous = true
        slider.target = self; slider.action = #selector(changed)
        slider.setAccessibilityLabel("Pause duration in minutes")
        slider.setAccessibilityHelp("Choose a whole number from 1 to 30 minutes.")
        let range = stack([text("1 min", size: 11), slider, text("30 min", size: 11)], vertical: false)
        let content = stack([valueLabel, range], spacing: 8)
        pin(content, to: self, inset: 0)
        range.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        slider.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        heightAnchor.constraint(equalToConstant: 70).isActive = true
        self.minutes = minutes
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func updateLabel() {
        valueLabel.stringValue = "Pause for \(minutes) \(minutes == 1 ? "minute" : "minutes")"
    }

    @objc private func changed() {
        minutes = Int(slider.doubleValue.rounded())
        onChange?(minutes)
    }
}
