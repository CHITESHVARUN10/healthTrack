import SwiftData
import SwiftUI
import WatchTrackKit

struct PhoneRootView: View {
    @Environment(PhoneAppModel.self) private var model
    @Environment(LiveWorkoutMirror.self) private var live
    @Environment(\.colorScheme) private var mode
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
            Tab("Settings", systemImage: "gearshape", value: 3) {
                NavigationStack { SettingsView(setup: $setup) }
            }
        }
        .environment(phoneCardio)
        .tint(Forge.accent(mode))
        .sheet(isPresented: $setup, onDismiss: { skipped = true }) {
            SplitSetup(existing: splitToEdit).tint(Forge.accent(mode))
        }
        .onAppear {
            guard !initialized else { return }
            initialized = true
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-demoData") { DemoData.seed(model) }
            if args.contains("-progress") || args.contains("-exercise") { tab = 1 }
            if args.contains("-history") { tab = 2 }
            if args.contains("-split") || args.contains("-setup") { setup = true }
            #if targetEnvironment(simulator)
            if args.contains("-liveLog") { DemoData.mirrorSet(live) }
            #endif
            #endif
            if !skipped && model.queries.activeSplit() == nil && !live.isLive { setup = true }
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
    @Environment(\.colorScheme) private var mode
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22).padding(.vertical, 14)
        }
        .background(Forge.page(mode))
        .foregroundStyle(Forge.ink(mode), Forge.ink(mode).opacity(0.75))
        .scrollDismissesKeyboard(.interactively)
    }
}

struct DayHeading: View {
    let title: String
    let index: Int
    let count: Int
    @Environment(\.colorScheme) private var mode

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Day \(index + 1) of \(count)").font(.headline).foregroundStyle(Forge.accent(mode))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    name.fixedSize()
                    Spacer(minLength: 0)
                    bar.frame(width: 145, height: 78)
                }
                VStack(alignment: .leading) { name; bar.frame(width: 145, height: 62) }
            }
        }
    }

    private var name: some View {
        Text(title).font(.system(size: 54, weight: .heavy).width(.condensed))
            .lineLimit(3).minimumScaleFactor(0.6)
    }

    private var bar: some View {
        Sleeve(count: count, selected: index).rotationEffect(.degrees(-9))
    }
}

struct PageHeading: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View { Text(title).font(.title2.weight(.heavy).width(.condensed)) }
}

extension PhoneAppModel {
    func startPhoneSession(_ day: SplitDay?) -> WorkoutSession {
        let session = writer.startSession(dayTitle: day?.title ?? "Free session", splitID: day?.split?.id,
                                          dayIndex: day?.index, source: .phone)
        SyncEngine.shared.send(writer.commit(session))
        return session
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
