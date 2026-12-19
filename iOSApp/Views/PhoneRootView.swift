import Photos
import SwiftData
import SwiftUI
import WatchTrackKit

struct PhoneRootView: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(PhoneAppModel.self) private var model
    @Environment(LiveWorkoutMirror.self) private var live
    @Environment(\.colorScheme) private var mode
    @Environment(\.scenePhase) private var phase
    @State private var removal = RecentRemoval()
    @State private var tab = 0
    @State private var todayPath = NavigationPath()
    @State private var setup = false
    @State private var initialized = false
    @AppStorage("skippedSetup") private var skipped = false
    @State private var phoneCardio = PhoneCardioTracker()

    private var splitToEdit: TrainingSplit? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-setup") { return nil }
        #endif
        return model.queries.activeSplit()
    }

    var body: some View {
        TabView(selection: $tab) {
            Tab("Today", systemImage: "dumbbell", value: 0) {
                NavigationStack(path: $todayPath) { TodayView(setup: $setup) }
            }
            Tab("Progress", systemImage: "chart.xyaxis.line", value: 1) { ProgressScreen() }
            Tab("History", systemImage: "book.closed", value: 2) { HistoryScreen() }
            Tab("Body", systemImage: "figure.stand", value: 4) { BodyScreen() }
            Tab("Settings", systemImage: "gearshape", value: 3) {
                NavigationStack { SettingsView(setup: $setup) }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { UndoNotice(removal: removal) }
        .environment(removal)
        .environment(phoneCardio)
        .tint(theme.accent(mode))
        .sheet(isPresented: $setup, onDismiss: { skipped = true }) {
            SplitSetup(existing: splitToEdit).tint(theme.accent(mode))
        }
        .onAppear {
            guard !initialized else { return }
            initialized = true
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-demoData") { DemoData.seed(model) }
            if Review.isOneOf("progress", "exercise", "cardio", "steps", "steps30", "records", "manual", "bests", "record", "attach", "picker", "cardioRecords") { tab = 1 }
            if Review.isOneOf("measure", "measureGuide", "measureParts", "measureSummary", "measureSite", "measureHow", "measureHistory", "measureEdit", "body", "measurements", "weigh", "photos", "media", "compare", "overlay", "import", "camera", "video") { tab = 4 }
            if Review.isOneOf("settings", "themes") { tab = 3 }
            if Review.isOneOf("swapDay", "reorder", "swapped") { tab = 0 }
            if Review.isOneOf("route", "routeReplay", "routeSplits", "routeLive", "visits", "treadmill") { tab = 2 }
            #if targetEnvironment(simulator)
            if args.contains("-sampleLibrary") {
                Task {
                    if model.media.access == .unknown { await model.media.requestAccess() }
                    Review.linkSamples(model)
                }
            }
            #endif
            if args.contains("-history") { tab = 2 }
            if args.contains("-split") || args.contains("-setup") { setup = true }
            #if targetEnvironment(simulator)
            if Review.isOneOf("liveLog", "liveRest", "liveSet", "choose") { DemoData.mirrorSet(live) }
            #endif
            #endif
            if !skipped && model.queries.activeSplit() == nil && !live.isLive { setup = true }
        }
        .task(id: phase) {
            if phase == .active {
                let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
                if access != .notDetermined &&
                    ((access == .limited && model.media.access != .limited) ||
                     (access == .authorized && model.media.access != .full) ||
                     ((access == .denied || access == .restricted) && model.media.access != .denied)) {
                    await model.media.requestAccess()
                }
                await model.refreshOnForeground()
            }
        }
        .sensoryFeedback(.success, trigger: model.freshRecords.map(\.id)) { _, ids in !ids.isEmpty }
        .sensoryFeedback(.success, trigger: live.snapshot?.lastSetRecords) { old, new in
            old?.isEmpty != false && new?.isEmpty == false
        }
        .onChange(of: live.isLive) {
            if live.isLive { todayPath = NavigationPath(); tab = 0 }
        }
        .alert("Watch connection", isPresented: Binding(get: { live.errorMessage != nil }, set: {
            if !$0 { live.errorMessage = nil }
        })) {
            Button("OK") {}
        } message: {
            Text(live.errorMessage ?? "")
        }
    }
}

struct LogPage<Content: View>: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: theme.id == .imprint ? 12 : 24, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, theme.id == .imprint ? 24 : 22).padding(.vertical, 14)
        }
        .background {
            if theme.id == .imprint { ImprintPaper() } else { theme.page(mode) }
        }
        .foregroundStyle(theme.id == .imprint ? Color.printText : theme.ink(mode))
        .scrollDismissesKeyboard(.interactively)
    }
}

struct DayHeading: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let title: String
    let index: Int
    let count: Int
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize = 56.0

    var body: some View {
        VStack(spacing: 6) {
            DayMark(count: count, index: index).frame(height: theme.id == .switchback ? 220 : 175)
            Label("Day \(index + 1) of \(count)", systemImage: "chevron.down")
                .font(.subheadline.bold()).foregroundStyle(theme.accent(mode))
            Text(title).font(theme.heading(min(70, titleSize)))
                .lineLimit(2).minimumScaleFactor(0.55).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).contentShape(Rectangle())
    }
}

struct PageHeading: View {
    @Environment(\.trainingTheme) private var theme
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View { Text(title).font(theme.section).accessibilityAddTraits(.isHeader) }
}

extension PhoneAppModel {
    func startPhoneSession(_ day: SplitDay?, oneOff: Bool? = nil) -> WorkoutSession {
        let skips = oneOff ?? (day.flatMap { d in d.split.map { queries.isOneOff(d, in: $0) } } ?? false)
        let session = writer.startSession(dayTitle: day?.title ?? "Free session", splitID: day?.split?.id,
                                          dayIndex: day?.index, dayID: day?.id, oneOff: skips, source: .phone)
        SyncEngine.shared.send(writer.commit(session))
        return session
    }

    // MARK: Rotation changes (synced to the watch through the split record)

    /// Makes `day` the plan for the day of `date` (today or tomorrow). `justOnce` keeps the rotation where it was.
    func swapDay(to day: SplitDay, on date: Date = .now, justOnce: Bool) {
        guard let split = day.split else { return }
        SyncEngine.shared.send(writer.swap(split, to: day, on: date, justOnce: justOnce))
    }

    func clearSwap() {
        guard let split = queries.activeSplit() else { return }
        SyncEngine.shared.send(writer.clearSwap(split))
    }

    /// From the start of `date`'s day, run the days in `order`, beginning with its first.
    func restartRotation(order: [SplitDay], from date: Date) {
        guard let split = queries.activeSplit() else { return }
        SyncEngine.shared.send(writer.restart(split, order: order, from: date))
    }

    func clearRestart() {
        guard let split = queries.activeSplit() else { return }
        SyncEngine.shared.send(writer.clearRestart(split))
    }

    // MARK: Tape measurements

    /// `readings` are in the profile's length unit.
    @discardableResult
    func logTape(_ readings: [BodySite: Double], note: String? = nil, date: Date = .now) -> TapeCheckIn {
        let (checkIn, item) = TapeLog(context: container.mainContext).log(readings, unit: profile.lengthUnit, note: note, date: date)
        SyncEngine.shared.send(item)
        return checkIn
    }

    /// Call after editing a check-in's readings, date or note.
    func saveTape(_ checkIn: TapeCheckIn) {
        SyncEngine.shared.send(TapeLog(context: container.mainContext).commit(checkIn))
    }

    func deleteTape(_ checkIn: TapeCheckIn) {
        SyncEngine.shared.send(TapeLog(context: container.mainContext).delete(checkIn))
    }

    func finishPhoneSession(_ session: WorkoutSession) {
        writer.finish(session)
        SyncEngine.shared.send(writer.commit(session))
    }

    func saveCardio(_ record: CardioSession) throws {
        container.mainContext.insert(record)
        do { try container.mainContext.save() }
        catch { container.mainContext.rollback(); throw error }
        SyncEngine.shared.send(.cardio(record.record))
        let outcome = records.evaluate(cardio: record)
        SyncEngine.shared.send(outcome.sync)
        freshRecords = outcome.beaten
    }
}

/// Switch reading order to a single column when Dynamic Type needs the width.
struct AdaptiveRow<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    @ViewBuilder var content: () -> Content

    var body: some View {
        let layout = size.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
        layout { content() }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

// System secondary text can disappear against the chalk background in bright light.
extension ShapeStyle where Self == Color {
    nonisolated static var logSecondary: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(white: 0.76, alpha: 1)
                : UIColor(red: 0.29, green: 0.36, blue: 0.45, alpha: 1)
        })
    }
}
