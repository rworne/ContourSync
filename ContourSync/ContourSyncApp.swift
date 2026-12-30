import SwiftUI
import ContourCore

@main struct ContourSyncApp: App {
    @StateObject private var model = AppModel()
    var body: some Scene { WindowGroup { ContentView(model: model, bluetooth: model.bluetooth) } }
}

private enum PresentedSheet: Identifiable {
    case annotation(AnnotationSelection)
    case clock(ClockDifferencePrompt)
    case manualEntry
    case settings
    var id: String {
        switch self {
        case .annotation(let selection): return "annotation:" + selection.id
        case .clock(let prompt): return "clock:" + prompt.id.uuidString
        case .manualEntry: return "manualEntry"
        case .settings: return "settings"
        }
    }
}

struct ContentView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var bluetooth: MeterConnection
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab = 0
    @State private var presentedSheet: PresentedSheet?
    @State private var deleting: GlucoseReading?
    @State private var showImportConfirmation = false
    @State private var showHealthConfirmation = false
    @State private var showClockConfirmation = false
    @State private var showRestoreConfirmation = false
    @State private var showingGraph = false
    @State private var graphRange: GraphRange = .sevenDay
    @State private var averagesRange: AveragesRange = .seven
    @AppStorage("meterTimezone") private var timezone = TimeZone.current.identifier
    @AppStorage("confirmedMeterClock") private var confirmedClock = false

    private var deviceTitle: String {
        if let model = bluetooth.deviceDetails["model"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !model.isEmpty {
            return model
        }
        if let saved = bluetooth.savedMeterName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !saved.isEmpty {
            return saved
        }
        return "ContourSync"
    }

    var body: some View {
        let latestToday = GlucoseAnalytics.latestReadingToday(from: model.readings)
        let listReadings = latestToday.map { latest in
            model.readings.filter { $0.id != latest.id }
        } ?? model.readings

        TabView(selection: $selectedTab) {
            NavigationStack {
                VStack(spacing: 12) {
                    LatestReadingCard(
                        reading: latestToday,
                        edit: { reading, kind in
                            presentedSheet = .annotation(AnnotationSelection(reading: reading, kind: kind))
                        },
                        delete: { reading in deleting = reading }
                    )

                    if let error = model.error {
                        Text(error).foregroundStyle(.red).font(.caption).textSelection(.enabled)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("My Readings")
                                .font(.headline)
                            Spacer()
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) { showingGraph.toggle() }
                            } label: {
                                Label(
                                    showingGraph ? "List" : "Graph",
                                    systemImage: showingGraph ? "list.bullet" : "chart.xyaxis.line"
                                )
                                .font(.subheadline.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color(.tertiarySystemFill), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("toggleReadingsGraph")
                        }

                        if showingGraph {
                            GlucoseGraphView(readings: model.readings, selectedRange: $graphRange)
                        } else if listReadings.isEmpty {
                            ContentUnavailableView(
                                latestToday == nil ? "No readings yet" : "No earlier readings",
                                systemImage: "drop",
                                description: Text(
                                    latestToday == nil
                                        ? "Your meter readings appear here after import."
                                        : "Your latest reading is shown above."
                                )
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ScrollView {
                                LazyVStack(spacing: 10) {
                                    ForEach(listReadings) { reading in
                                        ReadingCard(
                                            reading: reading,
                                            edit: { kind in presentedSheet = .annotation(AnnotationSelection(reading: reading, kind: kind)) },
                                            delete: { deleting = reading }
                                        )
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 180, maxHeight: .infinity, alignment: .topLeading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))

                    MyAveragesCard(readings: model.readings, selectedRange: $averagesRange)
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
                .background(Color(.systemGroupedBackground))
                .navigationTitle(deviceTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        HStack(spacing: 14) {
                            Button { presentedSheet = .settings } label: {
                                Image(systemName: "gearshape")
                            }
                            .accessibilityLabel("Settings")
                            Button { presentedSheet = .manualEntry } label: {
                                Image(systemName: "plus")
                            }
                            .accessibilityLabel("Add manual reading")
                        }
                    }
                }
            }.tabItem { Label("Readings", systemImage: "drop") }.tag(0)

            NavigationStack {
                List {
                    Section("Meter connection") {
                        Label(bluetooth.status, systemImage: "antenna.radiowaves.left.and.right")
                        Toggle("Automatically connect and import", isOn: $bluetooth.automaticEnabled)
                        Text("Watches for your remembered meter and imports when it is available. Keep Bluetooth on. iOS controls background timing; force-quitting stops background connections.")
                            .font(.caption).foregroundStyle(.secondary)
                        if let savedName = bluetooth.savedMeterName {
                            LabeledContent("Remembered meter", value: savedName)
                            Button("Reconnect \(savedName)") { bluetooth.reconnectSavedMeter() }.disabled(bluetooth.busy)
                        }
                        Text("Wake an already paired meter with Bluetooth enabled. Use pairing mode to discover a new meter. Close other apps connected to it.").font(.subheadline).foregroundStyle(.secondary)
                        Button(bluetooth.scanning ? "Stop scan" : "Find nearby meters") {
                            if bluetooth.scanning { bluetooth.stopScan() } else { bluetooth.scan() }
                        }.disabled(bluetooth.busy)
                        if bluetooth.busy { Button("Disconnect and pause", role: .destructive) { bluetooth.disconnect() } }
                    }
                    Section("Device details") {
                        deviceField("Name", key: "name")
                        deviceField("Manufacturer", key: "manufacturer")
                        deviceField("Model", key: "model")
                        deviceField("Serial number", key: "serialNumber")
                        deviceField("Hardware version", key: "hardware")
                        deviceField("Firmware version", key: "firmware")
                        deviceField("Software version", key: "software")
                        deviceField("PnP ID", key: "pnpID")
                        Text("Known Contour hardware identifiers are mapped to their product name and model. Other values come from the meter. “Not exposed” means no value is available. The advertised Bluetooth name is shown above.").font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Meter date and time") {
                        Text(bluetooth.clockStatus).font(.subheadline)
                        Toggle("Ask to correct meter time", isOn: $bluetooth.clockPromptsEnabled)
                        Picker("Prompt when off by", selection: $bluetooth.clockPromptThreshold) {
                            ForEach([60.0, 120.0, 300.0, 600.0], id: \.self) { seconds in Text("\(Int(seconds / 60)) minutes").tag(seconds) }
                        }
                        Text("Checks the meter clock on each connection. If prompts are off, the meter clock stays unchanged until you choose to set it manually.").font(.caption).foregroundStyle(.secondary)
                        Button(bluetooth.settingClock ? "Setting meter clock…" : "Set meter date and time from iOS") { showClockConfirmation = true }
                            .disabled(!bluetooth.canSetClock || bluetooth.settingClock || bluetooth.checkingClock || bluetooth.clockDifference != nil || bluetooth.importing)
                        Text("Uses the iPhone’s current date, time, and local time zone. A read-back check confirms whether the meter accepted the change.").font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Nearby devices") {
                        if bluetooth.devices.isEmpty { Text("No devices found yet").foregroundStyle(.secondary) }
                        ForEach(bluetooth.devices) { device in
                            Button { bluetooth.connect(device) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(device.name).font(.headline)
                                    Text("\(device.rssi) dBm · \(device.id.uuidString.prefix(8))").font(.caption)
                                    if !device.services.isEmpty { Text(device.services).font(.caption.monospaced()) }
                                }
                            }.disabled(bluetooth.busy)
                        }
                    }
                    Section("Reading import") {
                        Button("Check meter record count") { bluetooth.checkRecordCount() }.disabled(!bluetooth.importReady || bluetooth.importing || bluetooth.settingClock || bluetooth.checkingClock || bluetooth.clockDifference != nil)
                        Picker("Meter time zone", selection: $timezone) {
                            ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { Text($0).tag($0) }
                        }.disabled(bluetooth.importing || bluetooth.settingClock)
                        Toggle("Meter date and time are correct in this zone", isOn: $confirmedClock).disabled(bluetooth.importing)
                        Button(bluetooth.importing ? "Working…" : "Import stored readings") { showImportConfirmation = true }
                            .disabled(!bluetooth.importReady || bluetooth.importing || bluetooth.settingClock || bluetooth.checkingClock || bluetooth.clockDifference != nil || !confirmedClock || model.error != nil)
                        Text("Automatic imports use this time zone. Already imported and locally deleted records are skipped. Health sync is controlled separately below.").font(.caption).foregroundStyle(.secondary)
                        Button("Restore deleted readings") { showRestoreConfirmation = true }
                    }
                    Section("Control solution tests") {
                        if model.controlSolutions.isEmpty {
                            Text("No control solution tests recorded yet").foregroundStyle(.secondary)
                        } else {
                            ForEach(model.controlSolutions) { test in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(test.mgdL.formatted(.number.precision(.fractionLength(0...1)))) mg/dL")
                                            .font(.subheadline.weight(.semibold))
                                            .monospacedDigit()
                                        Text(test.date.formatted(date: .abbreviated, time: .shortened))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text("Seq \(test.sequence)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Text("Keeps the latest 10 control solution tests separately. They are excluded from Readings, averages, graphs, and Apple Health.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Section("Apple Health") {
                        Toggle("Automatically save to Apple Health", isOn: Binding(get: { model.healthEnabled }, set: { enabled in Task { await model.setHealthEnabled(enabled) } })).disabled(model.authorizingHealth)
                        Text(model.healthStatus).font(.subheadline)
                        Button(model.syncing ? "Syncing…" : "Check and sync pending readings") { showHealthConfirmation = true }
                            .disabled(!model.healthEnabled || model.syncing || model.readings.isEmpty)
                        Text("Each imported reading is checked against visible Health glucose samples before saving. Matching originals are kept. Enable Blood Glucose read and write access; HealthKit cannot tell this app whether read access is denied, so hidden samples cannot be checked.").font(.caption).foregroundStyle(.secondary)
                    }
                    if let error = model.error { Section { Text(error).foregroundStyle(.red) } }
                }.navigationTitle("Connect")
            }.tabItem { Label("Connect", systemImage: "sensor.tag.radiowaves.forward") }.tag(1)

            NavigationStack {
                List {
                    Section {
                        Text("Contains nearby device names and Bluetooth identifiers. Review before sharing.").font(.caption).foregroundStyle(.secondary)
                        ShareLink(item: bluetooth.diagnosticText) { Label("Share diagnostic", systemImage: "square.and.arrow.up") }
                        Button("Clear diagnostic log") { bluetooth.log.removeAll() }
                    }
                    Section("Session log") {
                        ForEach(Array(bluetooth.log.enumerated()), id: \.offset) { _, entry in Text(entry).font(.caption.monospaced()).textSelection(.enabled) }
                    }
                }.navigationTitle("Diagnostic")
            }.tabItem { Label("Diagnostic", systemImage: "waveform.path.ecg") }.tag(2)
        }
        .task { applyTimezone(); bluetooth.startMonitoring(); await model.prepareHealthSync() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                bluetooth.startMonitoring(); presentClockPromptIfPossible()
                Task { await model.prepareHealthSync() }
            }
        }
        .onChange(of: timezone) { _, _ in applyTimezone() }
        .sheet(item: $presentedSheet, onDismiss: scheduleClockPrompt) { sheet in
            switch sheet {
            case .annotation(let selection): AnnotationEditor(model: model, reading: selection.reading, kind: selection.kind)
            case .clock(let prompt): ClockComparisonSheet(bluetooth: bluetooth, prompt: prompt)
            case .manualEntry: ManualReadingSheet(model: model)
            case .settings:
                SettingsSheet(
                    model: model,
                    bluetooth: bluetooth,
                    timezone: $timezone,
                    openConnect: { selectedTab = 1 },
                    openDiagnostic: { selectedTab = 2 }
                )
            }
        }
        .onChange(of: bluetooth.clockDifference?.id) { _, id in
            if case .clock(let shown) = presentedSheet, shown.id != id { presentedSheet = nil }
            if id != nil { presentClockPromptIfPossible() }
        }
        .onChange(of: model.authorizingHealth) { _, busy in if !busy { scheduleClockPrompt() } }
        .onChange(of: hasConfirmation) { _, active in if !active { scheduleClockPrompt() } }
        .alert("Delete reading?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) { if let deleting { model.delete(deleting) }; deleting = nil }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: { Text("Removes this card from ContourSync. The meter and Apple Health stay unchanged. Automatic imports keep it hidden until you choose Restore deleted readings in Connect.") }
        .confirmationDialog("Import meter history?", isPresented: $showImportConfirmation, titleVisibility: .visible) {
            Button("Import to this iPhone") { applyTimezone(); bluetooth.importRecords() }
        } message: { Text("Meter times will use \(timezone). Verify the meter clock before importing.") }
        .confirmationDialog("Save readings to Apple Health?", isPresented: $showHealthConfirmation, titleVisibility: .visible) {
            Button("Authorize and sync") { Task { await model.syncHealth() } }
        } message: { Text("Checks for existing readings first. Matching samples from other apps are left unchanged.") }
        .confirmationDialog("Set meter clock from iOS?", isPresented: $showClockConfirmation, titleVisibility: .visible) {
            Button("Set date and time") { bluetooth.setClockFromPhone() }
        } message: { Text("Uses the iPhone’s current date, time, and local time zone.") }
        .confirmationDialog("Restore locally deleted readings?", isPresented: $showRestoreConfirmation, titleVisibility: .visible) {
            Button("Restore readings") { model.restoreDeleted() }
        }
    }
    private var hasConfirmation: Bool {
        deleting != nil || showImportConfirmation || showHealthConfirmation || showClockConfirmation || showRestoreConfirmation
    }
    private func presentClockPromptIfPossible() {
        guard scenePhase == .active, presentedSheet == nil, !model.authorizingHealth, !hasConfirmation, let prompt = bluetooth.clockDifference else { return }
        presentedSheet = .clock(prompt)
    }
    private func scheduleClockPrompt() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            presentClockPromptIfPossible()
        }
    }
    private func applyTimezone() { bluetooth.timezone = TimeZone(identifier: timezone) ?? .current }
    private func deviceField(_ title: String, key: String) -> some View {
        LabeledContent(title, value: bluetooth.deviceDetails[key] ?? "Not exposed").textSelection(.enabled)
    }
}

struct ReadingCard: View {
    let reading: GlucoseReading
    let edit: (AnnotationKind) -> Void
    let delete: () -> Void
    @State private var editing = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(reading.mgdL, format: .number.precision(.fractionLength(0...1))).font(.system(size: 38, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("mg/dL").foregroundStyle(.secondary)
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Image(systemName: reading.synced ? "checkmark.icloud" : "iphone")
                    Text(reading.existingHealthSample ? "Already in Health" : reading.synced ? "In Health" : "Pending Health sync").font(.caption2)
                }.foregroundStyle(.secondary)
            }
            Text(reading.date.formatted(date: .abbreviated, time: .shortened)).font(.headline)
            if reading.annotations.meal != .unspecified || reading.annotations.fasting != .unspecified {
                Text([reading.annotations.meal == .unspecified ? nil : reading.annotations.meal.rawValue, reading.annotations.fasting == .unspecified ? nil : reading.annotations.fasting.rawValue].compactMap { $0 }.joined(separator: " · ")).font(.subheadline)
            }
            if !reading.annotations.notes.isEmpty { Text(reading.annotations.notes).font(.subheadline).textSelection(.enabled) }
            if let filename = reading.annotations.foodPhotoFilename, let url = FoodPhotoStore.url(filename), let photo = UIImage(contentsOfFile: url.path) {
                Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: 180).clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Food photo")
            }
            if let activity = reading.annotations.activity {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        if !activity.description.isEmpty { Text(activity.description) }
                        Text([activity.durationMinutes.map { "\($0.formatted()) minutes" }, activity.intensity.rawValue].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: "figure.walk") }.font(.subheadline)
            }
            if let meal = reading.annotations.foodMeal {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        if !meal.description.isEmpty { Text(meal.description) }
                        if let amount = meal.carbohydrateAmount, let unit = meal.carbUnit { Text("Carbs: \(amount.formatted()) \(unit.symbol)").foregroundStyle(.secondary) }
                        if let other = meal.otherCarbsGrams { Text("Other carbs: \(other.formatted()) g").foregroundStyle(.secondary) }
                    }
                } icon: { Image(systemName: "fork.knife") }.font(.subheadline)
            }
            if let medication = reading.annotations.medication {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        if !medication.description.isEmpty { Text(medication.description) }
                        if let kind = medication.insulinKind { Text(kind.rawValue).foregroundStyle(.secondary) }
                    }
                } icon: { Image(systemName: "pills") }.font(.subheadline)
            }
            if !reading.annotations.place.isEmpty { Label(reading.annotations.place, systemImage: "mappin.and.ellipse").font(.caption) }
            if let area = reading.annotations.approximateLocation { Text(area).font(.caption).foregroundStyle(.secondary) }
            if let captured = reading.annotations.locationCapturedAt {
                Text("Location captured \(captured.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
            }
            if editing {
                HStack(spacing: 0) {
                    ForEach(AnnotationKind.allCases) { kind in
                        Button { edit(kind) } label: {
                            Image(systemName: kind.symbol).font(.title3).frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(kind.hasValue(reading.annotations) ? Color.accentColor : Color.secondary)
                        }.buttonStyle(.plain).accessibilityLabel(kind.title).accessibilityIdentifier("annotation_" + kind.rawValue)
                    }
                }.transition(.opacity.combined(with: .move(edge: .top)))
            }
            HStack {
                Button { withAnimation(.easeInOut(duration: 0.2)) { editing.toggle() } } label: {
                    Label(editing ? "Done" : "Edit", systemImage: editing ? "checkmark" : "square.and.pencil")
                }.font(.subheadline).accessibilityIdentifier("editReading")
                Spacer()
                Button(role: .destructive, action: delete) { Image(systemName: "trash").padding(8) }
                    .accessibilityLabel("Delete reading from \(reading.date.formatted())")
            }
        }.padding(16)
            .background(
                GlucoseTheme.cardBackground(for: GlucoseRanges.zone(for: reading.mgdL)),
                in: RoundedRectangle(cornerRadius: 16)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(GlucoseTheme.cardBorder(for: GlucoseRanges.zone(for: reading.mgdL)), lineWidth: 1)
            )
    }
}

