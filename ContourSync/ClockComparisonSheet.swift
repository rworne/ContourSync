import SwiftUI

struct ClockComparisonSheet: View {
    @ObservedObject var bluetooth: MeterConnection
    let prompt: ClockDifferencePrompt
    @Environment(\.dismiss) private var dismiss
    @State private var doNotPromptAgain = false
    private var differenceText: String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]; formatter.maximumUnitCount = 2; formatter.unitsStyle = .full
        let amount = formatter.string(from: abs(prompt.difference)) ?? "a few minutes"
        return "Your meter is about \(amount) \(prompt.difference < 0 ? "behind" : "ahead of") your iPhone."
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Label("Meter time differs", systemImage: "clock.badge.exclamationmark").font(.title2.bold())
                    Text(differenceText)
                    VStack(alignment: .leading, spacing: 14) {
                        LabeledContent("Meter", value: prompt.meterDate.formatted(date: .abbreviated, time: .standard))
                        LabeledContent("iPhone", value: prompt.phoneDate.formatted(date: .abbreviated, time: .standard))
                    }.font(.subheadline).padding().background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                    Text("Correct the meter to the iPhone’s current date and time, or leave the meter as-is.").font(.subheadline)
                    Button { doNotPromptAgain.toggle() } label: {
                        Label("Do not prompt again", systemImage: doNotPromptAgain ? "checkmark.square.fill" : "square")
                    }.buttonStyle(.plain).accessibilityAddTraits(doNotPromptAgain ? [.isSelected] : [])
                    Text("This disables future prompts for this meter. It does not turn on automatic time correction. You can re-enable prompts in Connect.").font(.caption).foregroundStyle(.secondary)
                    Button("Correct time") { resolve(correct: true) }.buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                    Button("Leave as-is") { resolve(correct: false) }.buttonStyle(.bordered).frame(maxWidth: .infinity)
                }.padding(24)
            }.background(Color(.systemGroupedBackground))
                .navigationTitle("Meter clock").navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
        .presentationDetents([.large])
    }
    private func resolve(correct: Bool) {
        bluetooth.resolveClockDifference(prompt.id, correct: correct, doNotPromptAgain: doNotPromptAgain)
        dismiss()
    }
}
