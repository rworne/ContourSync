import SwiftUI
import ContourCore

struct SettingsSheet: View {
    @ObservedObject var model: AppModel
    @ObservedObject var bluetooth: MeterConnection
    @Binding var timezone: String
    let openConnect: () -> Void
    let openDiagnostic: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Meter") {
                    Toggle("Automatically connect and import", isOn: $bluetooth.automaticEnabled)
                    Toggle("Ask to correct meter time", isOn: $bluetooth.clockPromptsEnabled)
                    Picker("Meter time zone", selection: $timezone) {
                        ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0).tag($0) }
                    }
                    Button("Open Connect tab") {
                        dismiss()
                        openConnect()
                    }
                }
                Section("Apple Health") {
                    Toggle(
                        "Automatically save to Apple Health",
                        isOn: Binding(
                            get: { model.healthEnabled },
                            set: { enabled in Task { await model.setHealthEnabled(enabled) } }
                        )
                    )
                    .disabled(model.authorizingHealth)
                    Text(model.healthStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("Target ranges (mg/dL)") {
                    rangeRow("Hypoglycemic", value: "< \(Int(GlucoseRanges.hypoglycemicUpper))", color: GlucoseTheme.iconColor(for: .hypoglycemic))
                    rangeRow("Normal", value: "\(Int(GlucoseRanges.hypoglycemicUpper))–\(Int(GlucoseRanges.normalUpper) - 1)", color: Color(red: 0.18, green: 0.56, blue: 0.27))
                    rangeRow("High normal", value: "\(Int(GlucoseRanges.normalUpper))–\(Int(GlucoseRanges.elevatedLower) - 1)", color: Color(red: 0.34, green: 0.72, blue: 0.38))
                    rangeRow("Elevated / Hyperglycemic", value: "≥ \(Int(GlucoseRanges.elevatedLower))", color: GlucoseTheme.iconColor(for: .elevated))
                }
                Section("Troubleshooting") {
                    Button("Open Diagnostic log") {
                        dismiss()
                        openDiagnostic()
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func rangeRow(_ title: String, value: String, color: Color) -> some View {
        HStack {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}
