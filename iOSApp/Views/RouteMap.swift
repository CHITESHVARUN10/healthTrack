import Charts
import MapKit
import SwiftUI
import WatchTrackKit

// MARK: - Shared route data

/// The route worked out once per session: analysis, coordinates and pace-coloured pieces.
struct RouteDrawing {
    let analysis: RouteAnalysis
    let coordinates: [CLLocationCoordinate2D]
    let pieces: [Piece]
    /// The pieces joined up between pauses, for the line drawn under them.
    let stretches: [Stretch]
    let splits: [RouteSplit]
    let elevation: [(km: Double, meters: Double)]
    static let bands = 5

    struct Piece: Identifiable {
        let id: Int
        let range: ClosedRange<Int>
        let band: Int
        let coordinates: [CLLocationCoordinate2D]
    }

    struct Stretch: Identifiable {
        let id: Int
        let coordinates: [CLLocationCoordinate2D]
    }

    init(_ points: [RoutePoint]) {
        analysis = RouteAnalysis(points)
        let coordinates = points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        self.coordinates = coordinates
        pieces = analysis.segments(bands: Self.bands).enumerated().map { i, segment in
            Piece(id: i, range: segment.range, band: segment.band, coordinates: Array(coordinates[segment.range]))
        }
        var joined: [ClosedRange<Int>] = []
        for piece in pieces {
            if let last = joined.last, last.upperBound == piece.range.lowerBound {
                joined[joined.count - 1] = last.lowerBound...piece.range.upperBound
            } else { joined.append(piece.range) }
        }
        stretches = joined.enumerated().map { Stretch(id: $0.offset, coordinates: Array(coordinates[$0.element])) }
        splits = analysis.splits()
        elevation = analysis.elevationProfile()
    }

    var start: CLLocationCoordinate2D? { coordinates.first }
    var finish: CLLocationCoordinate2D? { coordinates.last }

    /// Whole route with breathing room.
    var region: MKCoordinateRegion? {
        guard let b = analysis.bounds else { return nil }
        let span = MKCoordinateSpan(latitudeDelta: max((b.maxLat - b.minLat) * 1.45, 0.004),
                                    longitudeDelta: max((b.maxLon - b.minLon) * 1.45, 0.004))
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (b.minLat + b.maxLat) / 2, longitude: (b.minLon + b.maxLon) / 2),
                                  span: span)
    }

    /// Pace (seconds per km) at the slow and fast ends of the colour scale.
    var paceRange: (slow: Double, fast: Double) {
        let scale = analysis.speedScale
        return (1000 / max(scale.lowerBound, 0.1), 1000 / max(scale.upperBound, 0.1))
    }
}

/// Pace colours, slowest first. Each theme gets its own ramp, chosen to stay readable on a muted map.
struct RoutePalette {
    let colors: [Color]

    init(_ theme: TrainingTheme, _ mode: ColorScheme) {
        switch theme.id {
        case .imprint:
            colors = mode == .dark
                ? [Color(rgb: 0x7FA6FF), Color(rgb: 0x9C94FF), Color(rgb: 0xC27BFF), Color(rgb: 0xF266C9), Color(rgb: 0xFF5C7A)]
                : [Color(rgb: 0x7DA8F5), Color(rgb: 0x5C6CF2), Color(rgb: 0x4336EF), Color(rgb: 0x9A2BD8), Color(rgb: 0xE0247C)]
        case .switchback:
            colors = [TrainingTheme.mint, TrainingTheme.cyan, TrainingTheme.cream, TrainingTheme.gold, Color(rgb: 0xFF7A3D)]
        }
    }

    func color(_ band: Int) -> Color { colors[min(max(band, 0), colors.count - 1)] }
    func color(fraction: Double) -> Color { color(Int(fraction * Double(colors.count - 1) + 0.5)) }
    var gradient: Gradient { Gradient(colors: colors) }
}

enum PaceText {
    static func perKm(_ speed: Double) -> String { speed > 0.3 ? "\(WorkoutFormat.time(1000 / speed)) /km" : "–" }
}

// MARK: - Static map in the cardio detail

struct RouteMapSection: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let record: CardioSession
    @State private var drawing: RouteDrawing?
    @State private var replay = false
    @State private var reviewed = false

    var body: some View {
        Group {
            if let drawing, !drawing.analysis.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    RouteOverview(drawing: drawing)
                        .frame(height: 330)
                        .clipShape(RoundedRectangle(cornerRadius: theme.corner))
                        .overlay(alignment: .bottomTrailing) {
                            Button { replay = true } label: {
                                Label("Replay", systemImage: "play.fill").font(.headline)
                                    .padding(.horizontal, 16).frame(minHeight: 44)
                                    .background(theme.accent(mode), in: Capsule())
                                    .foregroundStyle(theme.id == .switchback ? TrainingTheme.midnight : .white)
                            }.padding(12).accessibilityHint("Plays the route back with the camera following you")
                        }
                    PaceLegend(drawing: drawing)
                    RouteFacts(drawing: drawing)
                    if drawing.splits.count > 1 {
                        PageHeading("Kilometre splits")
                        SplitBars(splits: drawing.splits, drawing: drawing)
                    }
                    if !drawing.elevation.isEmpty {
                        PageHeading("Elevation")
                        ElevationProfile(drawing: drawing)
                    }
                }
                .fullScreenCover(isPresented: $replay) { RouteReplay(drawing: drawing, title: record.mode.displayName) }
            } else if drawing == nil {
                // Holds the space (and runs the task below) while the route is worked out.
                theme.panel.frame(height: 330).clipShape(RoundedRectangle(cornerRadius: theme.corner))
            }
        }
        .task(id: record.id) {
            guard drawing == nil else { return }
            drawing = RouteDrawing(record.route)
            #if DEBUG
            if !reviewed, Review.isOneOf("routeReplay") { reviewed = true; replay = true }
            #endif
        }
    }
}

/// The map of one walk or run as a link to its details.
struct RoutePreview: View {
    @Environment(\.trainingTheme) private var theme
    let record: CardioSession
    @State private var drawing: RouteDrawing?

    var body: some View {
        NavigationLink { CardioDetail(record: record) } label: {
            VStack(alignment: .leading, spacing: 10) {
                Group {
                    if let drawing { RouteOverview(drawing: drawing, interactive: false).allowsHitTesting(false) } else { theme.panel }
                }
                .frame(height: 230).clipShape(RoundedRectangle(cornerRadius: theme.corner))
                AdaptiveRow {
                    Text(record.startedAt.formatted(.dateTime.weekday(.wide).day().month(.wide))).font(.headline)
                    Spacer()
                    Text("\(WorkoutFormat.number(record.effectiveDistanceMeters / 1000)) km").font(.headline.monospacedDigit())
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.logSecondary).accessibilityHidden(true)
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
        .accessibilityLabel("Map of your \(record.mode.displayName.lowercased()) on \(record.startedAt.formatted(date: .long, time: .omitted))")
        .task(id: record.id) { drawing = RouteDrawing(record.route) }
    }
}

/// The route's shape, small enough for a list row. Shows the activity's symbol until it's ready.
struct RouteSketch: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let record: CardioSession
    @State private var outline: [CGPoint] = []

    var body: some View {
        Group {
            if outline.isEmpty {
                Image(systemName: record.mode.symbol).font(.system(size: 26)).foregroundStyle(theme.accent(mode))
            } else {
                Canvas { context, size in
                    let inset = 5.0, side = min(size.width, size.height) - inset * 2
                    let points = outline.map { CGPoint(x: inset + $0.x * side, y: inset + $0.y * side) }
                    var line = Path()
                    line.addLines(points)
                    context.stroke(line, with: .color(theme.accent(mode)), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    if let start = points.first {
                        context.fill(Path(ellipseIn: CGRect(x: start.x - 4, y: start.y - 4, width: 8, height: 8)), with: .color(theme.ink(mode)))
                    }
                }
            }
        }
        .accessibilityHidden(true)
        .task(id: record.id) {
            guard outline.isEmpty, let data = record.routeData else { return }
            outline = await Task.detached { RouteMath.outline(RouteMath.decode(data)).map { CGPoint(x: $0.x, y: $0.y) } }.value
        }
    }
}

/// Said in place of the map when an outdoor session has no GPS track.
struct MissingRoute: View {
    let record: CardioSession
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("No map for this \(record.mode.isWalking ? "walk" : "run")", systemImage: "location.slash").font(.headline)
            Text(record.sourceRaw == DeviceSource.watch.rawValue
                 ? "Your watch didn’t save a GPS route. On the watch, open Settings, then Privacy & Security, then Location Services, and allow WatchTrack."
                 : "Your iPhone didn’t save a GPS route. Open Settings, then Privacy & Security, then Location Services, and allow WatchTrack.")
                .font(.footnote).foregroundStyle(.logSecondary)
        }.accessibilityElement(children: .combine)
    }
}

/// The whole route, pace coloured, with start, finish and fastest markers.
private struct RouteOverview: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let drawing: RouteDrawing
    /// Off for a picture inside a link, so taps and scrolling go to the page.
    var interactive = true
    @State private var position: MapCameraPosition = .automatic

    var body: some View {
        let palette = RoutePalette(theme, mode)
        Map(position: $position, interactionModes: interactive ? [.pan, .zoom, .rotate] : []) {
            RouteLines(drawing: drawing, palette: palette, casing: casing, upTo: nil)
            if let start = drawing.start {
                Annotation("Start", coordinate: start, anchor: .center) { EndMarker(kind: .start) }
            }
            if let finish = drawing.finish {
                Annotation("Finish", coordinate: finish, anchor: .center) { EndMarker(kind: .finish) }
            }
            if let i = drawing.analysis.fastestIndex {
                Annotation("Fastest \(PaceText.perKm(drawing.analysis.speeds[i]))", coordinate: drawing.coordinates[i], anchor: .bottom) {
                    Image(systemName: "bolt.fill").font(.caption.bold())
                        .foregroundStyle(theme.id == .switchback ? TrainingTheme.midnight : .white)
                        .frame(width: 26, height: 26).background(palette.color(RouteDrawing.bands - 1), in: Circle())
                        .overlay(Circle().stroke(casing, lineWidth: 2))
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapCompass() }
        .onAppear { if let region = drawing.region { position = .region(region) } }
    }

    private var casing: Color { mode == .dark || theme.id == .switchback ? TrainingTheme.midnight : .white }
}

/// Pace-coloured polylines over a casing line. `upTo` draws only the part before a point (for the replay).
private struct RouteLines: MapContent {
    let drawing: RouteDrawing
    let palette: RoutePalette
    let casing: Color
    /// Index of the last point reached and the interpolated position beyond it.
    let upTo: (index: Int, head: CLLocationCoordinate2D)?
    var width: CGFloat = 5

    var body: some MapContent {
        // Casing under everything keeps the colours readable on any map tile.
        ForEach(drawing.stretches) { stretch in
            MapPolyline(coordinates: stretch.coordinates)
                .stroke(casing.opacity(upTo == nil ? 1 : 0.55), style: StrokeStyle(lineWidth: width + 4, lineCap: .round, lineJoin: .round))
        }
        ForEach(drawing.pieces) { piece in
            if let coords = visible(piece) {
                MapPolyline(coordinates: coords)
                    .stroke(palette.color(piece.band), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
        }
    }

    private func visible(_ piece: RouteDrawing.Piece) -> [CLLocationCoordinate2D]? {
        guard let upTo, piece.range.upperBound > upTo.index else { return piece.coordinates }
        guard piece.range.lowerBound <= upTo.index else { return nil }
        return Array(drawing.coordinates[piece.range.lowerBound...upTo.index]) + [upTo.head]
    }
}

private struct EndMarker: View {
    enum Kind { case start, finish }
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let kind: Kind

    var body: some View {
        let ink = theme.id == .switchback ? TrainingTheme.midnight : .white
        Group {
            if kind == .start {
                Circle().fill(theme.accent(mode)).frame(width: 18, height: 18)
                    .overlay(Circle().stroke(ink, lineWidth: 3))
            } else {
                Image(systemName: "flag.checkered").font(.system(size: 11, weight: .bold)).foregroundStyle(ink)
                    .frame(width: 24, height: 24)
                    .background(theme.ink(mode), in: RoundedRectangle(cornerRadius: theme.id == .switchback ? 2 : 7))
            }
        }
        .accessibilityLabel(kind == .start ? "Start" : "Finish")
    }
}

private struct PaceLegend: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let drawing: RouteDrawing

    var body: some View {
        let palette = RoutePalette(theme, mode)
        let range = drawing.paceRange
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 2) {
                ForEach(palette.colors.indices, id: \.self) { i in
                    Rectangle().fill(palette.colors[i]).frame(height: 10)
                }
            }.clipShape(Capsule())
            HStack {
                Text("Slower  \(WorkoutFormat.time(range.slow)) /km")
                Spacer()
                Text("\(WorkoutFormat.time(range.fast)) /km  Faster")
            }.font(.footnote.weight(.medium).monospacedDigit()).foregroundStyle(.logSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Route colours run from slower, \(WorkoutFormat.time(range.slow)) per kilometre, to faster, \(WorkoutFormat.time(range.fast)) per kilometre")
    }
}

private struct RouteFacts: View {
    let drawing: RouteDrawing
    var body: some View {
        let a = drawing.analysis
        VStack(spacing: 10) {
            LabeledContent("Moving time", value: WorkoutFormat.time(a.movingTime))
            if a.duration - a.movingTime > 30 { LabeledContent("Paused", value: WorkoutFormat.time(a.duration - a.movingTime)) }
            if let gain = a.elevationGain { LabeledContent("Climb", value: "\(Int(gain.rounded())) m") }
        }
    }
}

private struct SplitBars: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let splits: [RouteSplit]
    let drawing: RouteDrawing

    var body: some View {
        let palette = RoutePalette(theme, mode)
        let scale = drawing.analysis.speedScale
        let fastest = splits.filter { $0.meters >= 900 }.map(\.pace).min()
        let slowest = splits.map(\.pace).max() ?? 1
        VStack(spacing: 8) {
            ForEach(splits, id: \.index) { split in
                let speed = split.seconds > 0 ? split.meters / split.seconds : 0
                let fraction = min(max((speed - scale.lowerBound) / max(scale.upperBound - scale.lowerBound, 0.01), 0), 1)
                HStack(spacing: 10) {
                    Text(split.meters < 999 ? "\(WorkoutFormat.number(split.meters / 1000)) km" : "Km \(split.index + 1)")
                        .font(.subheadline.weight(.semibold)).frame(width: 66, alignment: .leading)
                    GeometryReader { geo in
                        // Faster splits draw longer bars; the slowest is 40 % of the fastest.
                        let best = fastest ?? split.pace
                        let share = slowest > best ? 1 - 0.6 * (split.pace - best) / (slowest - best) : 1
                        RoundedRectangle(cornerRadius: theme.id == .switchback ? 1 : 5)
                            .fill(palette.color(fraction: fraction))
                            .frame(width: max(geo.size.width * min(max(share, 0.2), 1), 8))
                    }.frame(height: 22)
                    Text("\(WorkoutFormat.time(split.pace)) /km").font(.subheadline.monospacedDigit())
                        .frame(width: 84, alignment: .trailing)
                    if split.pace == fastest {
                        Image(systemName: "bolt.fill").font(.caption).foregroundStyle(theme.accent(mode)).accessibilityLabel("Fastest")
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct ElevationProfile: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let drawing: RouteDrawing

    var body: some View {
        let samples = drawing.elevation
        let low = (samples.map(\.meters).min() ?? 0) - 4
        Chart(samples.indices, id: \.self) { i in
            AreaMark(x: .value("Distance", samples[i].km), yStart: .value("Base", low), yEnd: .value("Altitude", samples[i].meters))
                .foregroundStyle(theme.accent(mode).opacity(0.18))
            LineMark(x: .value("Distance", samples[i].km), y: .value("Altitude", samples[i].meters))
                .foregroundStyle(theme.accent(mode)).lineStyle(StrokeStyle(lineWidth: 2))
        }
        .chartYScale(domain: low...((samples.map(\.meters).max() ?? 0) + 4))
        .chartXAxisLabel("km").chartYAxisLabel("m")
        .frame(height: 120)
        .accessibilityLabel("Elevation along the route")
    }
}

// MARK: - Replay

struct RouteReplay: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let drawing: RouteDrawing
    let title: String

    @State private var t: Double = 0
    @State private var playing = false
    @State private var rate = 1.0
    @State private var position: MapCameraPosition = .automatic
    @State private var heading: Double = 0
    @State private var finished = false

    /// A full session replays in about this many seconds at 1×.
    private var baseSeconds: Double { min(max(drawing.analysis.duration / 90, 16), 36) }
    private var start: Double { drawing.analysis.points.first?.t ?? 0 }
    private var end: Double { drawing.analysis.points.last?.t ?? 0 }

    var body: some View {
        let sample = drawing.analysis.sample(at: t)
        let palette = RoutePalette(theme, mode)
        ZStack(alignment: .bottom) {
            Map(position: $position, interactionModes: playing ? [] : [.pan, .zoom, .rotate, .pitch]) {
                RouteLines(drawing: drawing, palette: palette, casing: casing, upTo: head(sample), width: 6)
                if let start = drawing.start {
                    Annotation("Start", coordinate: start, anchor: .center) { EndMarker(kind: .start) }
                }
                if finished, let finish = drawing.finish {
                    Annotation("Finish", coordinate: finish, anchor: .center) { EndMarker(kind: .finish) }
                }
                if let sample, !finished {
                    Annotation("You", coordinate: CLLocationCoordinate2D(latitude: sample.lat, longitude: sample.lon), anchor: .center) {
                        Runner(color: palette.color(fraction: fraction(sample.speed)), casing: casing)
                    }
                }
            }
            .mapStyle(.standard(elevation: reduceMotion ? .flat : .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControls {}
            .ignoresSafeArea()

            controls(sample)
        }
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44)
                    .background(.regularMaterial, in: Circle())
            }.padding(.horizontal, 18).padding(.top, 8).accessibilityLabel("Close replay")
        }
        .onAppear {
            t = start
            heading = sample?.heading ?? 0
            if let region = drawing.region { position = .region(region) }
            #if DEBUG
            if Review.isOneOf("routeReplay") {
                // Mid-run frame for screenshots.
                t = start + (end - start) * 0.42
                heading = drawing.analysis.sample(at: t)?.heading ?? 0
                follow(jump: true)
                return
            }
            #endif
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { play() }
        }
        .task(id: playing) {
            guard playing else { return }
            var last = Date.now
            while !Task.isCancelled && playing {
                try? await Task.sleep(for: .milliseconds(33))
                let now = Date.now
                let dt = now.timeIntervalSince(last)
                last = now
                t = min(t + dt * (end - start) / baseSeconds * rate, end)
                follow(jump: false)
                if t >= end { complete() }
            }
        }
    }

    private var casing: Color { mode == .dark || theme.id == .switchback ? TrainingTheme.midnight : .white }

    private func fraction(_ speed: Double) -> Double {
        let scale = drawing.analysis.speedScale
        return min(max((speed - scale.lowerBound) / max(scale.upperBound - scale.lowerBound, 0.01), 0), 1)
    }

    /// Last point reached and the interpolated head, for the progressive line.
    private func head(_ sample: RouteSample?) -> (index: Int, head: CLLocationCoordinate2D)? {
        if finished { return nil }
        guard let sample else { return (0, drawing.coordinates.first ?? .init()) }
        return (drawing.analysis.index(at: sample.t), CLLocationCoordinate2D(latitude: sample.lat, longitude: sample.lon))
    }

    private func play() {
        if t >= end { t = start; finished = false }
        finished = false
        playing = true
        follow(jump: true)
    }

    private func complete() {
        playing = false
        finished = true
        Haptic.success()
        if let region = drawing.region {
            withAnimation(.easeInOut(duration: reduceMotion ? 0.01 : 1.8)) { position = .region(region) }
        }
    }

    /// Chase camera: behind and above the runner, turning smoothly toward the direction of travel.
    private func follow(jump: Bool) {
        guard let sample = drawing.analysis.sample(at: t) else { return }
        let centre = CLLocationCoordinate2D(latitude: sample.lat, longitude: sample.lon)
        if reduceMotion {
            // No flying camera: keep the whole route in view and let the dot move.
            if jump, let region = drawing.region { position = .region(region) }
            return
        }
        var delta = sample.heading - heading
        if delta > 180 { delta -= 360 } else if delta < -180 { delta += 360 }
        heading = (heading + (jump ? delta : delta * 0.06) + 360).truncatingRemainder(dividingBy: 360)
        let camera = MapCamera(centerCoordinate: centre, distance: 520, heading: heading, pitch: 62)
        if jump {
            withAnimation(.easeInOut(duration: 1.0)) { position = .camera(camera) }
        } else {
            position = .camera(camera)
        }
    }

    private func controls(_ sample: RouteSample?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(WorkoutFormat.number((sample?.meters ?? 0) / 1000)) km").font(theme.figure(40))
                    Text("Distance").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(PaceText.perKm(sample?.speed ?? 0)).font(theme.figure(26)).monospacedDigit()
                    Text("Pace here").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            Slider(value: Binding(get: { t }, set: { value in
                t = value
                finished = false
                follow(jump: false)
            }), in: start...max(end, start + 1)) { editing in
                if editing { playing = false }
            }
            .tint(theme.accent(mode))
            .accessibilityLabel("Position in the session")
            .accessibilityValue(WorkoutFormat.time(t - start))
            HStack(spacing: 12) {
                Button { playing ? (playing = false) : play() } label: {
                    Label(playing ? "Pause" : finished ? "Replay again" : "Play", systemImage: playing ? "pause.fill" : "play.fill")
                        .font(.headline).frame(minHeight: 44)
                }.buttonStyle(LiftButton())
                Picker("Replay speed", selection: $rate) {
                    Text("1×").tag(1.0)
                    Text("2×").tag(2.0)
                    Text("4×").tag(4.0)
                }.pickerStyle(.segmented).frame(width: 150)
            }
            Text("\(title) · \(WorkoutFormat.time(t - start)) of \(WorkoutFormat.time(end - start))")
                .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
        }
        .padding(20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: theme.corner))
        .padding(.horizontal, 12).padding(.bottom, 8)
    }
}

private struct Runner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let color: Color
    let casing: Color
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle().fill(color.opacity(0.28)).frame(width: 46, height: 46)
                .scaleEffect(pulse ? 1 : 0.55).opacity(pulse ? 0 : 1)
            Circle().fill(color).frame(width: 20, height: 20).overlay(Circle().stroke(casing, lineWidth: 4))
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeOut(duration: 1.3).repeatForever(autoreverses: false)) { pulse = true }
        }
        .accessibilityLabel("Your position")
    }
}

private enum Haptic {
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

// MARK: - Live route while recording on the phone

struct LiveRouteMap: View {
    @Environment(\.trainingTheme) private var theme
    @Environment(\.colorScheme) private var mode
    let route: [RoutePoint]
    @State private var position: MapCameraPosition = .userLocation(followsHeading: false, fallback: .automatic)

    var body: some View {
        let coords = route.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        Map(position: $position) {
            if coords.count > 1 {
                MapPolyline(coordinates: coords)
                    .stroke(mode == .dark || theme.id == .switchback ? TrainingTheme.midnight : .white,
                            style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: coords)
                    .stroke(theme.accent(mode), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            if let start = coords.first {
                Annotation("Start", coordinate: start, anchor: .center) { EndMarker(kind: .start) }
            }
            UserAnnotation()
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapUserLocationButton() }
        .clipShape(RoundedRectangle(cornerRadius: theme.corner))
        .accessibilityLabel("Map of your route so far")
    }
}
