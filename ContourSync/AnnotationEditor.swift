import SwiftUI
import PhotosUI
import AVFoundation
import ContourCore

// The order matches the toolbar in an expanded reading card.
enum AnnotationKind: String, CaseIterable, Identifiable {
    case photo, notes, activity, meal, medication, location
    var id: String { rawValue }
    var title: String {
        switch self {
        case .photo: return "Food photo"
        case .notes: return "Notes"
        case .activity: return "Add an activity"
        case .meal: return "Add a meal"
        case .medication: return "Add Medication"
        case .location: return "Location"
        }
    }
    var symbol: String {
        switch self {
        case .photo: return "camera"
        case .notes: return "note.text"
        case .activity: return "figure.walk"
        case .meal: return "fork.knife"
        case .medication: return "pills"
        case .location: return "mappin.and.ellipse"
        }
    }
    func hasValue(_ a: ReadingAnnotations) -> Bool {
        switch self {
        case .photo: return a.foodPhotoFilename != nil
        case .notes: return !a.notes.isEmpty
        case .activity: return a.activity != nil
        case .meal: return a.foodMeal != nil || a.meal != .unspecified || a.fasting != .unspecified
        case .medication: return a.medication != nil
        case .location: return a.locationCategory != nil || a.approximateLocation != nil || !a.place.isEmpty
        }
    }
}
struct AnnotationSelection: Identifiable {
    let reading: GlucoseReading
    let kind: AnnotationKind
    var id: String { reading.id + kind.rawValue }
}

struct AnnotationEditor: View {
    @ObservedObject var model: AppModel
    let reading: GlucoseReading
    let kind: AnnotationKind
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ReadingAnnotations
    @State private var saveError: String?
    @State private var duration: String
    @State private var carbs: String
    @State private var otherCarbs: String
    @State private var showUnits = false
    @State private var showCamera = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var photoRemoved = false
    @State private var loadingPhoto = false
    @StateObject private var location = LocationCapture()

    init(model: AppModel, reading: GlucoseReading, kind: AnnotationKind) {
        self.model = model; self.reading = reading; self.kind = kind
        _draft = State(initialValue: reading.annotations)
        _duration = State(initialValue: Self.numberText(reading.annotations.activity?.durationMinutes))
        _carbs = State(initialValue: Self.numberText(reading.annotations.foodMeal?.carbohydrateAmount))
        _otherCarbs = State(initialValue: Self.numberText(reading.annotations.foodMeal?.otherCarbsGrams))
    }
    var body: some View {
        NavigationStack {
            Form {
                switch kind {
                case .photo: photoCard
                case .notes: notesCard
                case .activity: activityCard
                case .meal: mealCard
                case .medication: medicationCard
                case .location: locationCard
                }
                if let saveError { Section { Text(saveError).foregroundStyle(.red) } }
            }
            .navigationTitle(kind.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(loadingPhoto || location.working) }
            }
            .confirmationDialog("Select Carb Units", isPresented: $showUnits, titleVisibility: .visible) {
                ForEach(CarbUnit.allCases, id: \.self) { unit in
                    Button(unit.rawValue) { var meal = draft.foodMeal ?? .init(); meal.carbUnit = unit; draft.foodMeal = meal }
                }
                Button("Cancel", role: .cancel) {}
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraCapture { image in
                    if let image {
                        // Convert camera pixels to a bounded, metadata-free preview.
                        photo = image.jpegData(compressionQuality: 0.9).flatMap(FoodPhotoStore.preview)
                        photoRemoved = false
                        if photo == nil { saveError = "The camera photo could not be loaded. Please try again." }
                    }
                    showCamera = false
                }.ignoresSafeArea()
            }
            .task {
                if kind == .meal && draft.foodMeal?.carbUnit == nil {
                    try? await Task.sleep(for: .milliseconds(350))
                    if !Task.isCancelled { showUnits = true }
                }
            }
            .task(id: selectedPhoto) {
                guard let selectedPhoto else { return }
                loadingPhoto = true; defer { if self.selectedPhoto == selectedPhoto { loadingPhoto = false } }
                do {
                    guard let data = try await selectedPhoto.loadTransferable(type: Data.self), !Task.isCancelled,
                          let image = FoodPhotoStore.preview(data) else {
                        if !Task.isCancelled { saveError = "This photo could not be loaded. Choose another image." }; return
                    }
                    photo = image; photoRemoved = false; saveError = nil
                } catch { if !Task.isCancelled { saveError = "Could not load photo: \(error.localizedDescription)" } }
            }
            .onReceive(location.$approximateArea) { area in
                guard let area else { return }
                draft.approximateLocation = area; draft.locationCapturedAt = location.capturedAt
                draft.latitude = nil; draft.longitude = nil
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var photoCard: some View {
        Section("Food photo") {
            if let preview = photo ?? existingPhoto {
                Image(uiImage: preview).resizable().scaledToFit().frame(maxHeight: 260).clipShape(RoundedRectangle(cornerRadius: 12))
                Button("Remove photo", role: .destructive) { selectedPhoto = nil; loadingPhoto = false; photo = nil; photoRemoved = true; draft.foodPhotoFilename = nil }
            }
            Button { Task { await openCamera() } } label: { Label("Take a photo", systemImage: "camera") }
            PhotosPicker(selection: $selectedPhoto, matching: .images) { Label("Add photo from library", systemImage: "photo.on.rectangle") }
            if loadingPhoto { ProgressView("Loading photo…") }
            Text("Saved with this reading on your iPhone. Photo location metadata is removed. Food photos are not sent to Apple Health.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private var existingPhoto: UIImage? {
        guard !photoRemoved, let name = draft.foodPhotoFilename, let url = FoodPhotoStore.url(name) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }
    private var notesCard: some View {
        Section("Notes") {
            TextField("Type your notes", text: $draft.notes, axis: .vertical).lineLimit(6...12)
        }
    }
    private var activityCard: some View {
        Section("Add an activity") {
            limitedField("Add an activity", text: activityBinding(\.description, fallback: ""))
            HStack {
                Text("Total duration")
                TextField("0", text: $duration).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                Text("minutes").foregroundStyle(.secondary)
            }
            Picker("Intensity", selection: activityBinding(\.intensity, fallback: .none)) {
                ForEach(ActivityIntensity.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if draft.activity != nil {
                Button("Remove activity", role: .destructive) { draft.activity = nil; duration = "" }
            }
        }
    }
    private var mealCard: some View {
        Group {
            Section("Meal") {
                Button { showUnits = true } label: {
                    HStack { Text("Carb units"); Spacer(); Text(draft.foodMeal?.carbUnit?.rawValue ?? "Select Carb Units").foregroundStyle(.secondary) }
                }
                limitedField("Meal description", text: mealBinding(\.description, fallback: ""))
                HStack {
                    Text("Carbohydrates")
                    TextField("0", text: $carbs).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    Text(draft.foodMeal?.carbUnit?.symbol ?? "—").foregroundStyle(.secondary)
                }
                HStack {
                    Text("Other carbs")
                    TextField("0", text: $otherCarbs).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    Text("g").foregroundStyle(.secondary)
                }
                if draft.foodMeal != nil {
                    Button("Remove meal details", role: .destructive) { draft.foodMeal = nil; carbs = ""; otherCarbs = "" }
                }
            }
            Section("Meal timing and fasting") {
                Picker("Meal timing", selection: $draft.meal) { ForEach(MealTiming.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                Picker("Fasting", selection: $draft.fasting) { ForEach(FastingStatus.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
            }
        }
    }
    private var medicationCard: some View {
        Section("Add Medication") {
            limitedField("Add medication", text: medicationBinding(\.description, fallback: ""))
            ForEach(InsulinKind.allCases, id: \.self) { choice in
                Button {
                    var medication = draft.medication ?? .init()
                    medication.insulinKind = medication.insulinKind == choice ? nil : choice
                    draft.medication = medication
                } label: {
                    HStack { Text(choice.rawValue); Spacer(); Image(systemName: draft.medication?.insulinKind == choice ? "checkmark.circle.fill" : "circle") }
                }.accessibilityAddTraits(draft.medication?.insulinKind == choice ? [.isSelected] : [])
            }
            if draft.medication != nil { Button("Remove medication", role: .destructive) { draft.medication = nil } }
        }
    }
    private var locationCard: some View {
        Group {
            Section("Location") {
                HStack {
                    ForEach(LocationCategory.allCases, id: \.self) { category in
                        Button {
                            draft.locationCategory = draft.locationCategory == category ? nil : category
                            draft.place = draft.locationCategory?.rawValue ?? ""
                        } label: {
                            Text(category.rawValue).frame(maxWidth: .infinity).padding(.vertical, 8)
                                .background(draft.locationCategory == category ? Color.accentColor.opacity(0.15) : Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain).accessibilityAddTraits(draft.locationCategory == category ? [.isSelected] : [])
                    }
                }
            }
            Section("Approximate location") {
                if let area = draft.approximateLocation { Label(area, systemImage: "location.circle") }
                Button { location.capture() } label: { Label("Use current approximate location", systemImage: "location") }.disabled(location.working)
                if location.working { ProgressView() }
                Text(location.status).font(.caption).foregroundStyle(.secondary)
                Text("Shows a neighborhood, town, or nearby area without a house number or street. This captures your area now, not where an older reading was taken.").font(.caption).foregroundStyle(.secondary)
                if draft.locationCategory != nil || draft.approximateLocation != nil || !draft.place.isEmpty || draft.latitude != nil {
                    Button("Remove location", role: .destructive) {
                        draft.place = ""; draft.locationCategory = nil; draft.approximateLocation = nil
                        draft.latitude = nil; draft.longitude = nil; draft.locationCapturedAt = nil
                    }
                }
            }
        }
    }

    private func limitedField(_ prompt: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(prompt, text: Binding(get: { text.wrappedValue }, set: { text.wrappedValue = AnnotationValidation.limited($0) }), axis: .vertical).lineLimit(2...4)
            Text("\(text.wrappedValue.count)/100").font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
    private func activityBinding<Value>(_ key: WritableKeyPath<ActivityDetails, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { draft.activity?[keyPath: key] ?? fallback }, set: { value in var item = draft.activity ?? .init(); item[keyPath: key] = value; draft.activity = item })
    }
    private func mealBinding<Value>(_ key: WritableKeyPath<MealDetails, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { draft.foodMeal?[keyPath: key] ?? fallback }, set: { value in var item = draft.foodMeal ?? .init(); item[keyPath: key] = value; draft.foodMeal = item })
    }
    private func medicationBinding<Value>(_ key: WritableKeyPath<MedicationDetails, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { draft.medication?[keyPath: key] ?? fallback }, set: { value in var item = draft.medication ?? .init(); item[keyPath: key] = value; draft.medication = item })
    }
    private static func numberText(_ value: Double?) -> String {
        guard let value else { return "" }
        return value.formatted(.number.grouping(.never).precision(.fractionLength(0...6)))
    }
    private func number(_ text: String, field: String) throws -> Double? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        let normalized = text.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
        guard let value = Double(normalized), value.isFinite, value >= 0 else { throw MeasurementError.invalid("Enter a valid, nonnegative value for \(field)") }
        return value
    }
    private func save() {
        var savedPhoto: String?
        do {
            if kind == .activity {
                let minutes = try number(duration, field: "duration")
                if draft.activity != nil || minutes != nil { var item = draft.activity ?? .init(); item.durationMinutes = minutes; draft.activity = item }
            }
            if kind == .meal {
                let amount = try number(carbs, field: "carbohydrates")
                let other = try number(otherCarbs, field: "other carbs")
                if draft.foodMeal != nil || amount != nil || other != nil {
                    var item = draft.foodMeal ?? .init(); item.carbohydrateAmount = amount; item.otherCarbsGrams = other; draft.foodMeal = item
                }
            }
            if kind == .location {
                // This editor saves area labels only, including when editing a legacy precise location.
                draft.latitude = nil; draft.longitude = nil
            }
            if let photo, kind == .photo { savedPhoto = try FoodPhotoStore.save(photo); draft.foodPhotoFilename = savedPhoto }
            try AnnotationValidation.validate(draft)
            if draft != reading.annotations { try model.update(reading, annotations: draft) }
            if kind == .photo, draft.foodPhotoFilename != reading.annotations.foodPhotoFilename { FoodPhotoStore.remove(reading.annotations.foodPhotoFilename) }
            dismiss()
        } catch {
            FoodPhotoStore.remove(savedPhoto)
            saveError = error.localizedDescription
        }
    }
    @MainActor private func openCamera() async {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else { saveError = "A camera is not available on this device. Choose a photo from the library instead."; return }
        let allowed: Bool
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: allowed = true
        case .notDetermined: allowed = await AVCaptureDevice.requestAccess(for: .video)
        default: allowed = false
        }
        guard allowed else { saveError = "Camera access is off. Enable it in iOS Settings, or choose a photo from the library."; return }
        showCamera = true
    }
}

private struct CameraCapture: UIViewControllerRepresentable {
    let completion: (UIImage?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController(); picker.sourceType = .camera; picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator; return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let completion: (UIImage?) -> Void
        init(completion: @escaping (UIImage?) -> Void) { self.completion = completion }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { completion(nil) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) { completion(info[.originalImage] as? UIImage) }
    }
}
