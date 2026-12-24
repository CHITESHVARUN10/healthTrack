import SwiftData
import SwiftUI
import WatchTrackKit

/// Today's swap, a scheduled order change, and the two buttons that make them. Sits under the week strip on Today.
struct RotationStrip: View {
    @Environment(PhoneAppModel.self) private var model
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let split: TrainingSplit
    /// Today's workout is finished, so a swap for today has served its purpose.
    var done = false
    @State private var swapping = false
    @State private var reordering = false
    @State private var reviewed = false

    var body: some View {
        let plan = split.plan
        let calendar = Calendar.current
        VStack(alignment: .leading, spacing: 10) {
            if let swap = plan.swap, calendar.startOfDay(for: swap.date) >= calendar.startOfDay(for: .now),
               !(done && calendar.isDateInToday(swap.date)),
               let day = split.days.first(where: { $0.id == swap.dayID }) {
                notice(icon: "arrow.left.arrow.right",
                       title: "\(calendar.isDateInToday(swap.date) ? "Today" : "Tomorrow"): \(day.title)",
                       detail: swap.justOnce ? "Just this once. The rotation stays where it was." : "The rotation carries on from \(day.title).",
                       action: "Undo") { model.clearSwap() }
            }
            if let restart = plan.upcomingRestart(at: .now) {
                let order = SplitScheduler.reorder(split.days.map(\.rotationDay), by: restart.order).map(\.title)
                notice(icon: "calendar.badge.clock",
                       title: "New order from \(restart.from.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))",
                       detail: order.joined(separator: " → "),
                       action: "Cancel") { model.clearRestart() }
            }
            AdaptiveRow {
                Button("Swap day", systemImage: "arrow.left.arrow.right") { swapping = true }
                    .buttonStyle(SmallKey())
                Button("Change order", systemImage: "arrow.up.arrow.down") { reordering = true }
                    .buttonStyle(SmallKey())
            }
        }
        .sheet(isPresented: $swapping) { SwapDaySheet(split: split) }
        .sheet(isPresented: $reordering) { OrderEditor(split: split) }
        #if DEBUG
        .onAppear {
            guard !reviewed else { return }
            reviewed = true
            swapping = Review.isOneOf("swapDay")
            reordering = Review.isOneOf("reorder")
        }
        #endif
    }

    private func notice(icon: String, title: String, detail: String, action: String, perform: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.headline).foregroundStyle(theme.accent(mode)).frame(width: 24).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.logSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(action, action: perform).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(theme.panel, in: RoundedRectangle(cornerRadius: theme.corner / 1.6))
        .accessibilityElement(children: .contain)
    }
}

/// A compact secondary key for the two rotation actions.
private struct SmallKey: ButtonStyle {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14).frame(minHeight: 44)
            .frame(maxWidth: .infinity)
            .foregroundStyle(theme.ink(mode))
            .background(theme.panel, in: RoundedRectangle(cornerRadius: theme.id == .switchback ? 2 : 14))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

// MARK: - Swap

struct SwapDaySheet: View {
    @Environment(PhoneAppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let split: TrainingSplit
    @State private var tomorrow = false
    @State private var chosen: UUID?
    @State private var justOnce = true

    var body: some View {
        let calendar = Calendar.current
        let date = tomorrow ? calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: .now))! : .now
        let planned = model.queries.rotationDay(for: split, now: date)
        let order = split.rotationDays(at: date)
        let pick = order.first { $0.id == chosen }
        NavigationStack {
            LogPage {
                Picker("Day", selection: $tomorrow) {
                    Text("Today").tag(false)
                    Text("Tomorrow").tag(true)
                }.pickerStyle(.segmented)
                if let planned {
                    Text("The rotation says \(planned.title) \(tomorrow ? "tomorrow" : "today").")
                        .font(.headline)
                }
                VStack(spacing: 0) {
                    ForEach(order) { day in
                        Button { chosen = day.id } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(day.title).font(.headline)
                                    Text(day.isRest ? "Rest" : "\(day.exerciseIDs.count) exercises")
                                        .font(.subheadline).foregroundStyle(.logSecondary)
                                }
                                Spacer()
                                if day.id == planned?.id { Text("Planned").font(.footnote.weight(.semibold)).foregroundStyle(.logSecondary) }
                                Image(systemName: chosen == day.id ? "checkmark.circle.fill" : "circle")
                                    .font(.title2).foregroundStyle(theme.accent(mode))
                            }.frame(minHeight: 56).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(day.id == planned?.id)
                            .accessibilityAddTraits(chosen == day.id ? .isSelected : [])
                        Divider()
                    }
                }
                if let pick {
                    PageHeading("After \(pick.title)")
                    choice(selected: justOnce, title: "Just this once",
                           detail: "Then back to the plan: \(planned?.title ?? "the next day") comes next.") { justOnce = true }
                    choice(selected: !justOnce, title: "Continue from here",
                           detail: "The rotation moves on: \(next(after: pick, in: order)?.title ?? "the next day") comes next.") { justOnce = false }
                }
            }
            .navigationTitle("Swap day").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let pick { model.swapDay(to: pick, on: date, justOnce: justOnce) }
                        dismiss()
                    }.disabled(pick == nil)
                }
            }
            .onChange(of: tomorrow) { chosen = nil }
            #if DEBUG
            .onAppear {
                if Review.isOneOf("swapDay") {
                    tomorrow = true
                    DispatchQueue.main.async {
                        let later = split.rotationDays(at: .now.addingTimeInterval(86_400))
                        let skip = model.queries.rotationDay(for: split, now: .now.addingTimeInterval(86_400))?.id
                        chosen = later.last { $0.id != skip }?.id
                    }
                }
            }
            #endif
        }
    }

    private func next(after day: SplitDay, in order: [SplitDay]) -> SplitDay? {
        guard let i = order.firstIndex(where: { $0.id == day.id }), !order.isEmpty else { return nil }
        return order[(i + 1) % order.count]
    }

    private func choice(selected: Bool, title: String, detail: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.title3).foregroundStyle(theme.accent(mode))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline).foregroundStyle(.logSecondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(selected ? theme.accent(mode).opacity(0.12) : theme.panel, in: RoundedRectangle(cornerRadius: theme.corner / 1.6))
            .overlay(RoundedRectangle(cornerRadius: theme.corner / 1.6).stroke(selected ? theme.accent(mode) : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Change order

struct OrderEditor: View {
    @Environment(PhoneAppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let split: TrainingSplit
    @State private var order: [SplitDay] = []
    @State private var when = Start.nextMonday
    @State private var custom = Date.now

    enum Start: Hashable { case nextMonday, today, date }

    private var nextMonday: Date { SplitScheduler.next(weekday: 2, after: .now) }
    private var start: Date {
        switch when {
        case .nextMonday: nextMonday
        case .today: Calendar.current.startOfDay(for: .now)
        case .date: Calendar.current.startOfDay(for: custom)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(order.enumerated()), id: \.element.id) { place, day in
                        HStack(spacing: 14) {
                            Text("\(place + 1)").font(theme.figure(24)).foregroundStyle(theme.accent(mode)).frame(width: 28)
                            Text(day.title).font(.headline)
                        }.frame(minHeight: 44)
                    }
                    .onMove { order.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    Text("Drag to set the order")
                }
                Section("Starts") {
                    Picker("Starts", selection: $when) {
                        Text("Next Monday, \(nextMonday.formatted(.dateTime.day().month(.abbreviated)))").tag(Start.nextMonday)
                        Text("Today").tag(Start.today)
                        Text("On a date").tag(Start.date)
                    }.pickerStyle(.inline).labelsHidden()
                    if when == .date {
                        DatePicker("Date", selection: $custom, in: Date.now..., displayedComponents: .date)
                    }
                }
                Section {
                    ForEach(Array(preview.enumerated()), id: \.offset) { _, item in
                        LabeledContent(item.date.formatted(.dateTime.weekday(.abbreviated).day()), value: item.title)
                    }
                } header: {
                    Text("First week")
                } footer: {
                    Text("Assumes one session a day. Until then the current order carries on. Each session after that moves to the next day in this order.")
                }
            }
            .listRowBackground(theme.panel)
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden).background(theme.page(mode))
            .navigationTitle("Change order").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.restartRotation(order: order, from: start)
                        dismiss()
                    }.disabled(order.isEmpty)
                }
            }
            .onAppear {
                guard order.isEmpty else { return }
                order = split.rotationDays()
                #if DEBUG
                // Review fixture: the user's planned order, Legs first.
                if Review.isOneOf("reorder"), let legs = order.firstIndex(where: { $0.title.hasPrefix("Legs") }) {
                    order = [order[legs]] + order.enumerated().filter { $0.offset != legs }.map(\.element).reversed()
                }
                #endif
            }
        }
    }

    /// Six sessions from the start date, one per day.
    private var preview: [(date: Date, title: String)] {
        guard !order.isEmpty else { return [] }
        return (0..<6).map { i in
            (Calendar.current.date(byAdding: .day, value: i, to: start) ?? start, order[i % order.count].title)
        }
    }
}
