import SwiftUI
import WatchTrackKit

struct SettingsView: View {
    @Environment(PhoneAppModel.self) private var model
    @Binding var setup: Bool
    @State private var status = ""
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    @State private var choosingTheme = false
    @State private var reading = false
    @State private var confirmDemo = false

    private func binding<T>(_ path: WritableKeyPath<AthleteProfile, T>) -> Binding<T> {
        Binding(get: { model.profile[keyPath: path] }, set: { value in model.updateProfile { $0[keyPath: path] = value } })
    }

    var body: some View {
        Form {
            Button { choosingTheme = true } label: {
                HStack {
                    Label("Theme", systemImage: "paintpalette")
                    Spacer()
                    Text(theme.id.displayName).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.secondary)
                }.frame(minHeight: 44)
            }
            Section("Training") {
                Picker("Weight", selection: binding(\.unit)) {
                    ForEach(WeightUnit.allCases, id: \.self) { unit in Text(unit.rawValue).tag(unit) }
                }
                Picker("Tape measurements", selection: binding(\.lengthUnit)) {
                    Text("Centimetres").tag(LengthUnit.cm)
                    Text("Inches").tag(LengthUnit.inch)
                }
                Stepper("Rest \(model.profile.defaultRestSeconds) seconds", value: binding(\.defaultRestSeconds),
                        in: 0...600, step: 5)
                Button(model.queries.activeSplit() == nil ? "Set up split" : "Edit split") { setup = true }
            }
            ReminderSettings()
            Section {
                Picker("Birth year", selection: binding(\.birthYear)) {
                    Text("Unset").tag(nil as Int?)
                    ForEach((1900...Calendar.current.component(.year, from: .now)).reversed(), id: \.self) {
                        Text(String($0)).tag(Optional($0))
                    }
                }
                Stepper("Resting \(Int(model.profile.restingHeartRate)) bpm",
                        value: binding(\.restingHeartRate), in: 25...150)
                Button(reading ? "Reading…" : "Read from Health") {
                    reading = true
                    Task {
                        await model.refreshFromHealth()
                        let found = await HealthService.shared.latestRestingHeartRate()
                        status = found == nil ? "No recent resting heart rate. Check Health access or enter it here." :
                            "Resting heart rate is \(Int(model.profile.restingHeartRate)) bpm."
                        reading = false
                    }
                }.disabled(reading)
                Toggle("Set max heart rate", isOn: Binding(get: { model.profile.maxHeartRateOverride != nil }, set: { on in
                    model.updateProfile { $0.maxHeartRateOverride = on ? $0.maxHeartRate().rounded() : nil }
                }))
                if model.profile.maxHeartRateOverride != nil {
                    Stepper("Max \(Int(model.profile.maxHeartRate())) bpm", value: Binding(
                        get: { model.profile.maxHeartRate() },
                        set: { value in model.updateProfile { $0.maxHeartRateOverride = value } }
                    ), in: 90...240)
                }
            } header: { Text("Heart rate") } footer: {
                Text("Grind uses your resting pulse and maximum heart rate. Your current max is \(Int(model.profile.maxHeartRate())) bpm.")
            }
            Section {
                LabeledContent("Watch", value: SyncEngine.shared.isReachable ? "Connected" :
                                SyncEngine.shared.isPaired ? "Paired" : "Unavailable")
                Button("Resync with watch") {
                    SyncEngine.shared.sendEverything()
                    status = SyncEngine.shared.isPaired ? "Resync requested." : "Pair a watch and install WatchTrack, then try again."
                }
            }
            #if DEBUG
            Button("Load demo data") { confirmDemo = true }
                .confirmationDialog("Add eight weeks of sample workouts and sync them to your watch?",
                                    isPresented: $confirmDemo, titleVisibility: .visible) {
                    Button("Load demo data") { status = DemoData.seed(model) }
                }
            #endif
        }
        .navigationTitle("Settings")
        .scrollContentBackground(.hidden)
        .background(theme.page(mode))
        .navigationDestination(isPresented: $choosingTheme) { ThemePicker() }
        #if DEBUG
        .onAppear { if Review.isOneOf("themes") { choosingTheme = true } }
        #endif
        .alert("WatchTrack", isPresented: Binding(get: { !status.isEmpty }, set: { if !$0 { status = "" } })) {
            Button("OK") {}
        } message: { Text(status) }
    }
}
