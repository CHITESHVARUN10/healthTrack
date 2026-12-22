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
        Group {
            if theme.id == .imprint {
                imprint
            } else {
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
                    heartSettings
                    syncSettings
                    demoButton
                }
                .navigationTitle("Settings")
                .scrollContentBackground(.hidden)
                .background(theme.page(mode))
            }
        }
        .navigationDestination(isPresented: $choosingTheme) { ThemePicker() }
        #if DEBUG
        .onAppear { if Review.isOneOf("themes") { choosingTheme = true } }
        #endif
        .alert("WatchTrack", isPresented: Binding(get: { !status.isEmpty }, set: { if !$0 { status = "" } })) {
            Button("OK") {}
        } message: { Text(status) }
    }

    private var imprint: some View {
        LogPage {
            ImprintTitle("Settings")
            Button { choosingTheme = true } label: {
                ImprintEntry(title: "Appearance", value: theme.id.displayName, petals: 8)
            }.buttonStyle(.plain).accessibilityLabel("Theme, " + theme.id.displayName)
            PageHeading("Training")
            VStack(spacing: 0) {
                Menu {
                    Picker("Weight", selection: binding(\.unit)) {
                        ForEach(WeightUnit.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } label: { ImprintEntry(title: "Weight unit", value: model.profile.unit.rawValue, menu: true) }
                ImprintRule()
                Menu {
                    Picker("Tape measurements", selection: binding(\.lengthUnit)) {
                        Text("Centimetres").tag(LengthUnit.cm)
                        Text("Inches").tag(LengthUnit.inch)
                    }
                } label: { ImprintEntry(title: "Tape measurements", value: model.profile.lengthUnit.symbol, menu: true) }
                ImprintRule()
                Button { setup = true } label: {
                    ImprintEntry(title: "Training split", value: model.queries.activeSplit() == nil ? "Set up" : "Edit")
                }
                ImprintRule()
                HStack {
                    restButton(-5)
                    Spacer()
                    ImprintNumber(value: String(model.profile.defaultRestSeconds), unit: "sec rest", size: 33)
                    Spacer()
                    restButton(5)
                }.padding(.vertical, 12)
            }.buttonStyle(.plain)
            PageHeading("Health & devices")
            VStack(spacing: 0) {
                NavigationLink {
                    LogPage {
                        ImprintTitle("Reminders")
                        ImprintBloom(count: model.profile.weighInIntervalDays).frame(height: 190)
                        ReminderSettings()
                    }.printNavigation(theme, title: "Reminders", context: "Check-ins")
                } label: {
                    ImprintEntry(title: "Check-in reminders", value: "\(model.profile.weighInIntervalDays) days")
                }
                ImprintRule()
                NavigationLink {
                    LogPage {
                        ImprintTitle("Heart rate")
                        heartSettings
                        PaceWaves(pace: nil).frame(height: 125).padding(.horizontal, -24)
                    }.printNavigation(theme, title: "Heart rate", context: "Settings")
                } label: {
                    ImprintEntry(title: "Resting heart rate", value: "\(Int(model.profile.restingHeartRate)) bpm")
                }
                ImprintRule()
                NavigationLink {
                    LogPage {
                        ImprintTitle("Apple Watch")
                        ImprintBloom(count: 8).frame(height: 196)
                        syncSettings
                    }.printNavigation(theme, title: "Apple Watch", context: "Settings")
                } label: {
                    ImprintEntry(title: "Apple Watch", value: SyncEngine.shared.isReachable ? "Connected" :
                                 SyncEngine.shared.isPaired ? "Paired" : "Unavailable")
                }
            }.buttonStyle(.plain)
            demoButton
        }.printNavigation(theme, title: "Settings", context: "WatchTrack")
    }

    private func restButton(_ step: Int) -> some View {
        let next = model.profile.defaultRestSeconds + step
        return Button {
            model.updateProfile { $0.defaultRestSeconds = next }
        } label: {
            Image(systemName: step > 0 ? "plus" : "minus").font(.title3).foregroundStyle(Color.printAccent)
                .frame(width: 52, height: 52).background(Color.printTile, in: Circle())
        }.disabled(!(0...600).contains(next)).accessibilityLabel(step > 0 ? "Increase rest" : "Decrease rest")
    }

    private var heartSettings: some View {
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
    }

    private var syncSettings: some View {
        Section {
            LabeledContent("Watch", value: SyncEngine.shared.isReachable ? "Connected" :
                            SyncEngine.shared.isPaired ? "Paired" : "Unavailable")
            Button("Resync with watch") {
                SyncEngine.shared.sendEverything()
                status = SyncEngine.shared.isPaired ? "Resync requested." : "Pair a watch and install WatchTrack, then try again."
            }
        }
    }

    @ViewBuilder private var demoButton: some View {
        #if DEBUG
        Button("Load demo data") { confirmDemo = true }
            .confirmationDialog("Add eight weeks of sample workouts and sync them to your watch?",
                                isPresented: $confirmDemo, titleVisibility: .visible) {
                Button("Load demo data") { status = DemoData.seed(model) }
            }
        #endif
    }
}
