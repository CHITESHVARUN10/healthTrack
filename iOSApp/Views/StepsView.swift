import Accessibility
import Charts
import SwiftUI
import WatchTrackKit

struct StepsView: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    @Environment(\.scenePhase) private var phase
    @State private var days = 7
    @State private var data: [Sample] = []
    @State private var loading = true
    @State private var selected: Date?
    @State private var usingSamples = false
    @State private var failure = ""
    @State private var requesting = false
    @State private var distances: [Date: Double] = [:]
    private var distance: Double { distances.values.reduce(0, +) }

    private var selection: Sample? {
        guard let selected else { return data.last }
        return data.first { Calendar.current.isDate($0.date, inSameDayAs: selected) } ?? data.last
    }

    private var total: Double { data.reduce(0) { $0 + $1.value } }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if theme.id == .imprint {
                ImprintTabs(names: ["7 days", "30 days"], selection: Binding(get: { days == 7 ? 0 : 1 },
                                                                          set: { days = $0 == 0 ? 7 : 30 }))
            } else {
                Picker("Range", selection: $days) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                }.pickerStyle(.segmented)
            }
            if loading {
                ProgressView("Reading steps…").frame(maxWidth: .infinity, minHeight: 120)
            } else if total == 0 {
                ContentUnavailableView {
                    if theme.id == .imprint {
                        ImprintBloom(count: 8).frame(height: 178)
                        PageHeading("No steps from Health")
                    } else { Label("No steps from Health", systemImage: "figure.walk") }
                } description: {
                    Text("Allow step access in Health and carry your iPhone or wear your watch while walking.")
                } actions: {
                    Button(requesting ? "Checking…" : "Check Health access") {
                        requesting = true
                        Task {
                            do {
                                try await HealthService.shared.requestAuthorization()
                                await read()
                            } catch { failure = error.localizedDescription }
                            requesting = false
                        }
                    }.buttonStyle(LiftButton()).disabled(requesting)
                }
                if !failure.isEmpty { Text(failure) }
            } else if let current = selection {
                if theme.id == .imprint {
                    ImprintSteps(data: data, current: current, distance: distances[current.date].flatMap { $0 == 0 && current.value > 0 ? nil : $0 }, total: total, selected: $selected)
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Calendar.current.isDateInToday(current.date) ? "Today" : current.date.formatted(date: .long, time: .omitted))
                            .font(.headline)
                        Text("\(Int(current.value.rounded())) steps").font(theme.figure(52))
                    }.accessibilityElement(children: .combine)
                    Chart(data) { point in
                        BarMark(x: .value("Day", point.date, unit: .day), y: .value("Steps", point.value))
                            .foregroundStyle(point.date == current.date ? theme.plate : theme.accent(mode))
                            .cornerRadius(3)
                    }
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day, count: days == 7 ? 1 : 6)) {
                            AxisValueLabel(format: days == 7 ? .dateTime.weekday(.abbreviated) : .dateTime.month().day())
                        }
                    }
                    .chartXSelection(value: $selected)
                    .frame(height: 220)
                    .accessibilityChartDescriptor(SeriesDescription(title: "Steps", unit: "steps", data: data))
                    LabeledContent("Daily average", value: Int((total / Double(data.count)).rounded()).formatted())
                    LabeledContent("Total steps", value: Int(total.rounded()).formatted())
                    if distance > 0 {
                        LabeledContent("Walking and running", value: "\(WorkoutFormat.number(distance / 1000)) km")
                    }
                    Text("Health combines phone and watch readings. Days without step data count as zero.")
                        .font(.footnote).foregroundStyle(.logSecondary)
                }
                #if DEBUG
                if usingSamples {
                    Text("Simulator sample").font(.caption.bold())
                }
                #endif
            }
        }
        .task(id: "\(days)-\(phase)") {
            guard phase == .active else { return }
            await read()
        }
        #if DEBUG
        .onAppear { if Review.isOneOf("steps30") { days = 30 } }
        #endif
    }

    private func read() async {
        let range = days
        loading = true
        failure = ""
        let now = Date.now
        let samples = await HealthService.shared.dailySteps(days: range, now: now)
        let walking = await HealthService.shared.dailyWalkingDistance(days: range, now: now)
        guard !Task.isCancelled, days == range else { return }
        data = samples.filter { $0.day <= now }.suffix(range).map { Sample($0.day, $0.steps) }
        distances = Dictionary(walking.filter { $0.day <= now }.suffix(range).map { ($0.day, $0.steps) }, uniquingKeysWith: +)
        #if DEBUG && targetEnvironment(simulator)
        usingSamples = Review.isOneOf("sampleSteps") && total == 0
        if usingSamples {
            data = (0..<range).map { n in
                let date = Calendar.current.date(byAdding: .day, value: n + 1 - range, to: now) ?? now
                return Sample(date, Double(4500 + ((30 - range + n) * 3119 + 670) % 7900))
            }
            if theme.id == .imprint { distances = Dictionary(uniqueKeysWithValues: data.map { ($0.date, $0.value * 0.76) }) }
        }
        #endif
        selected = nil
        loading = false
    }
}

struct SeriesDescription: AXChartDescriptorRepresentable {
    let title: String
    let unit: String
    let data: [Sample]
    var pace = false
    var corrected: [Date] = []

    func makeChartDescriptor() -> AXChartDescriptor {
        let labels = data.map {
            $0.date.formatted(date: .abbreviated, time: unit == "steps" ? .omitted : .shortened)
                + (corrected.contains($0.date) ? ", treadmill correction" : "")
        }
        let minimum = min(0, data.map(\.value).min() ?? 0)
        let maximum = max(1, data.map(\.value).max() ?? 1)
        let x = AXCategoricalDataAxisDescriptor(title: "Date", categoryOrder: labels)
        let y = AXNumericDataAxisDescriptor(title: title, range: minimum...maximum, gridlinePositions: []) { value in
            if pace {
                return "\(Int(value) / 60) minutes \(Int(value) % 60) seconds per kilometre"
            }
            return "\(value.formatted(.number.precision(.fractionLength(0...2)))) \(unit)"
        }
        let points = zip(labels, data).map { AXDataPoint(x: $0.0, y: $0.1.value) }
        let series = AXDataSeriesDescriptor(name: title, isContinuous: true, dataPoints: points)
        let summary = data.last.map { latest in
            let value = pace ? WorkoutFormat.time(latest.value) + " per kilometre" : "\(WorkoutFormat.number(latest.value)) \(unit)"
            return "\(data.count) readings. Latest, \(value) on \(labels.last ?? "")."
        }
        return AXChartDescriptor(title: title, summary: summary, xAxis: x, yAxis: y,
                                 additionalAxes: [], series: [series])
    }

    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {
        let new = makeChartDescriptor()
        descriptor.title = new.title
        descriptor.summary = new.summary
        descriptor.xAxis = new.xAxis
        descriptor.yAxis = new.yAxis
        descriptor.series = new.series
    }
}
