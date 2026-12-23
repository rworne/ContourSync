import SwiftUI
import ContourCore

struct ManualReadingSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var glucoseText = ""
    @State private var date = Date()
    @State private var meal: MealTiming = .unspecified
    @State private var fasting: FastingStatus = .unspecified
    @State private var notes = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Blood glucose") {
                    HStack {
                        TextField("Enter value", text: $glucoseText)
                            .keyboardType(.decimalPad)
                            .font(.title3.monospacedDigit())
                        Text("mg/dL").foregroundStyle(.secondary)
                    }
                    DatePicker("Date and time", selection: $date, in: ...Date())
                }
                Section("Optional details") {
                    Picker("Meal timing", selection: $meal) {
                        ForEach(MealTiming.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Fasting", selection: $fasting) {
                        ForEach(FastingStatus.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    TextField("Notes", text: $notes, axis: .vertical)
                        .lineLimit(2...5)
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Add Reading")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        let trimmed = glucoseText.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
        guard let value = Double(normalized), value.isFinite, value > 0, value <= 1000 else {
            errorMessage = "Enter a valid glucose value between 1 and 1000 mg/dL."
            return
        }
        var annotations = ReadingAnnotations()
        annotations.meal = meal
        annotations.fasting = fasting
        annotations.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try model.addManualReading(mgdL: value, date: date, annotations: annotations)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
