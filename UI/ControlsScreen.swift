import SwiftUI

struct ControlsScreen: View {
    @ObservedObject var manager: CameraManager
    let limits: ControlLimits
    let lens: String?
    @State private var draft: ControlValues
    @Environment(\.dismiss) private var dismiss

    init(manager: CameraManager, limits: ControlLimits) {
        self.manager = manager
        self.limits = limits
        let state = manager.state
        lens = state.selectedID
        var start = limits.draft(state.actual)
        start.exposure = state.requested.exposure
        start.white = state.requested.white
        start.focus = state.requested.focus
        _draft = State(initialValue: start)
    }

    private func lockCurrent() {
        draft = limits.draft(manager.state.actual)
        draft.exposure = limits.exposure
        draft.white = limits.white
        draft.focus = limits.focus
    }

    private func apply(_ values: ControlValues) {
        manager.capture.applyControls(values, for: lens)
        dismiss()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(footer: Text("Lock current fills the sliders from the live camera. Apply to confirm. Reset restores automatic capture immediately.")) {
                    Text(manager.state.telemetry).font(.caption.monospacedDigit())
                    HStack {
                        Button("Lock current") { lockCurrent() }
                        Spacer()
                        Button("Reset to Auto") { apply(ControlValues()) }
                    }.buttonStyle(.borderless)
                }
                Section(header: Text(limits.exposure ? "Manual exposure" : "Exposure unavailable")) {
                    Toggle("ISO and shutter", isOn: $draft.exposure)
                    if draft.exposure && limits.exposure {
                        logarithmic("ISO", value: $draft.iso, range: limits.iso,
                                    label: String(format: "%.1f", draft.iso))
                        HStack {
                            Button("Min ISO") { draft.iso = limits.iso.lowerBound }
                            Spacer()
                            ForEach([50, 100, 200, 400, 800], id: \.self) { iso in
                                if limits.iso.contains(Double(iso)) {
                                    Button(String(iso)) { draft.iso = Double(iso) }
                                }
                            }
                        }.buttonStyle(.borderless).font(.caption)
                        logarithmic("Shutter", value: $draft.seconds, range: limits.seconds,
                                    label: String(format: "1/%.1f s", 1/draft.seconds))
                        HStack {
                            Menu("Shutter presets") {
                                ForEach([30, 50, 60, 100, 120, 125, 250, 500, 1000, 2000, 4000, 8000, 16000, 32000], id: \.self) { rate in
                                    if limits.seconds.contains(1/Double(rate)) {
                                        Button("1/\(rate) s") { draft.seconds = 1/Double(rate) }
                                    }
                                }
                            }
                            Spacer()
                            Button("−⅓") { step(-1) }
                            Button("+⅓") { step(1) }
                        }.buttonStyle(.bordered)
                    }
                }
                .disabled(!limits.exposure)

                Section(header: Text(limits.white ? "RGB gains" : "White balance unavailable"),
                        footer: Text(draft.white ? "The lowest gain is normalized to 1.00 when applied." : "")) {
                    Toggle("Lock white balance", isOn: $draft.white)
                    if draft.white && limits.white {
                        channel("Red", $draft.red)
                        channel("Green", $draft.green)
                        channel("Blue", $draft.blue)
                    }
                }
                .disabled(!limits.white)

                Section(header: Text(limits.focus ? "Lens position" : "Focus control unavailable")) {
                    Toggle("Lock focus", isOn: $draft.focus)
                    if draft.focus && limits.focus {
                        HStack {
                            Text("Near")
                            Slider(value: $draft.position, in: 0...1).accessibilityLabel("Lens position")
                            Text("Far")
                            Text(String(format: "%.3f", draft.position)).monospacedDigit()
                        }
                    }
                }
                .disabled(!limits.focus)
            }
            .navigationTitle("Controls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") { apply(draft) }
                        .disabled(!limits.accepts(draft) || !manager.state.ready)
                }
            }
        }
        .tint(.orange)
        .presentationDetents([.medium, .large])
        .onChange(of: manager.state.ready) { if !$0 { dismiss() } }
    }

    private func step(_ direction: Double) {
        let proposed = draft.seconds * pow(2.0, direction/3)
        draft.seconds = min(limits.seconds.upperBound, max(limits.seconds.lowerBound, proposed))
    }

    private func logarithmic(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                             label: String) -> some View {
        let scaled = Binding<Double>(
            get: { log2(value.wrappedValue) },
            set: { value.wrappedValue = min(range.upperBound, max(range.lowerBound, exp2($0))) }
        )
        return VStack {
            HStack { Text(title); Spacer(); Text(label).monospacedDigit() }
            Slider(value: scaled, in: log2(range.lowerBound)...log2(range.upperBound))
                .accessibilityLabel(Text(title)).accessibilityValue(Text(label))
        }
    }

    private func channel(_ title: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(title).frame(width: 55, alignment: .leading)
            Slider(value: value, in: 1...limits.maxGain).accessibilityLabel(Text(title))
            Text(String(format: "%.3f", value.wrappedValue)).monospacedDigit()
        }
    }
}
