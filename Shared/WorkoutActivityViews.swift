import SwiftUI
import WatchTrackKit

// Live Activity views. They take plain values rather than an ActivityViewContext so the app's debug
// review screen can draw exactly the same views for screenshots.

typealias LiveState = WorkoutActivityAttributes.ContentState

/// The colours a theme uses on the lock screen card (`island` = false) or inside the always-black Dynamic Island.
struct LiveLook {
    let theme: TrainingTheme
    private(set) var background: Color
    let ink: Color
    let muted: Color
    let work: Color
    let rest: Color
    let heart: Color
    let scheme: ColorScheme

    init(_ id: AppTheme, island: Bool = false) {
        theme = TrainingTheme(id)
        switch id {
        case .forge:
            background = Forge.iron; ink = Forge.chalk; work = Forge.powder; rest = Forge.saffron; heart = Forge.chalk
            scheme = .dark
        case .bumperPlate:
            background = TrainingTheme.rubber; ink = .white; work = .white; rest = TrainingTheme.plates[2]
            heart = Color(rgb: 0xFF8495); scheme = .dark
        case .thermal:
            background = Color(rgb: 0x140A2E); ink = Color(rgb: 0xF5EDFF); work = TrainingTheme.heat[5]
            rest = TrainingTheme.heat[3]; heart = TrainingTheme.rose; scheme = .dark
        case .meetPoster:
            background = island ? .black : Color(rgb: 0xF3F5F7); ink = island ? .white : TrainingTheme.printInk
            work = TrainingTheme.pink; rest = TrainingTheme.pink; heart = island ? TrainingTheme.yellow : TrainingTheme.blue
            scheme = island ? .dark : .light
        case .wallTimer:
            background = .black; ink = .white; work = TrainingTheme.amber; rest = TrainingTheme.red
            heart = TrainingTheme.cyan; scheme = .dark
        }
        muted = ink.opacity(0.72)
        if island && id != .meetPoster {
            // The island is always black; keep each theme's accents but drop its card colour.
            background = .black
        }
    }
}

// MARK: - Pieces

/// The big readout: rest countdown, live reps, or workout time.
struct LiveHero: View {
    let attributes: WorkoutActivityAttributes
    let state: LiveState
    let look: LiveLook
    let size: CGFloat

    var body: some View {
        Group {
            if let range = state.restRange {
                Text(timerInterval: range, countsDown: true, showsHours: false)
                    .font(look.theme.figure(size))
                    .displayInk(rest: true, large: size > 40)
                    .foregroundStyle(look.rest)
                    .frame(width: size * (look.theme.id == .wallTimer ? 2.6 : 2.15), alignment: .leading)
            } else if state.phase == .lifting || state.phase == .logging {
                Text(digits(state.reps))
                    .font(look.theme.figure(size))
                    .displayInk(large: size > 40)
                    .foregroundStyle(look.work)
            } else {
                Text(timerInterval: attributes.startedAt...Date.distantFuture, countsDown: false, showsHours: true)
                    .font(look.theme.figure(size * 0.62))
                    .foregroundStyle(look.ink)
                    .frame(width: size * 2.4, alignment: .leading)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.6).monospacedDigit()
    }

    private func digits(_ n: Int) -> String { look.theme.id == .wallTimer && n < 10 ? "0\(n)" : "\(n)" }
}

struct LiveHeart: View {
    let bpm: Int?
    let look: LiveLook
    let size: CGFloat

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "heart.fill").font(.system(size: size * 0.55, weight: .bold))
            Text(bpm.map(String.init) ?? "–").font(look.theme.figure(size)).monospacedDigit()
        }
        .foregroundStyle(look.heart)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bpm.map { "Heart rate \($0)" } ?? "Waiting for heart rate")
    }
}

/// Rest drains as a bar in the theme's rest colour; while lifting, the theme's rep marks fill in.
struct LiveProgress: View {
    let state: LiveState
    let look: LiveLook

    var body: some View {
        if let range = state.restRange {
            ProgressView(timerInterval: range, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.linear)
                .tint(look.rest)
                .accessibilityLabel("Rest remaining")
        } else if (state.phase == .lifting || state.phase == .logging) && state.reps > 0 {
            RepProgress(durations: Array(repeating: 1, count: state.reps))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Recent sets as small chips in the theme's print language. The newest carries the record badge.
struct LiveSets: View {
    let state: LiveState
    let look: LiveLook

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(state.recent.enumerated()), id: \.offset) { index, set in
                let newest = index == state.recent.count - 1
                chip(newest && state.records > 0 ? "\(set)  best" : set, index: index, newest: newest)
            }
        }
        .font(.caption.weight(.bold)).monospacedDigit().lineLimit(1)
    }

    @ViewBuilder private func chip(_ text: String, index: Int, newest: Bool) -> some View {
        let best = newest && state.records > 0
        switch look.theme.id {
        case .wallTimer:
            Text(text).foregroundStyle(best ? TrainingTheme.amber : look.muted)
        case .meetPoster:
            Text(text).padding(.horizontal, 6).padding(.vertical, 3)
                .foregroundStyle(TrainingTheme.printInk)
                .background(best ? TrainingTheme.pink : TrainingTheme.yellow)
        case .bumperPlate:
            Text(text).padding(.horizontal, 7).padding(.vertical, 3)
                .foregroundStyle(index % 4 == 2 ? Color.black : .white)
                .background(best ? TrainingTheme.plates[1] : TrainingTheme.plates[index % 2 == 0 ? 0 : 3],
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        case .thermal:
            Text(text).padding(.horizontal, 7).padding(.vertical, 3)
                .foregroundStyle(.white)
                .background(best ? TrainingTheme.heat[3] : TrainingTheme.heat[1 + index % 2], in: Capsule())
        case .forge:
            Text(text).padding(.horizontal, 7).padding(.vertical, 3)
                .foregroundStyle(best ? Forge.iron : look.ink)
                .background(best ? Forge.saffron : Forge.powder.opacity(0.18), in: Capsule())
        }
    }
}

extension LiveState {
    var headline: String {
        guard let exercise else { return phase == .finished ? "Workout done" : "Choosing exercise" }
        return phase == .ready || phase == .choosing ? exercise : "\(exercise), set \(setNumber)"
    }

    var status: String {
        switch phase {
        case .choosing: "\(exercisesDone) of \(max(exercisesPlanned, exercisesDone)) exercises done"
        case .ready: "Lift to start set \(setNumber)"
        case .lifting: "Counting reps on your watch"
        case .logging: "Confirm the weight on your watch"
        case .resting: "Rest. Lift again to start set \(setNumber)"
        case .finished: "\(exercisesDone) exercises logged"
        }
    }

    var heroLabel: String {
        switch phase {
        case .resting: "Rest"
        case .lifting, .logging: "Reps"
        default: "Time"
        }
    }
}

// MARK: - Lock screen

struct LiveLockScreen: View {
    let attributes: WorkoutActivityAttributes
    let state: LiveState

    var body: some View {
        let look = LiveLook(state.theme)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(state.headline).font(.headline).lineLimit(1)
                Spacer(minLength: 8)
                LiveHeart(bpm: state.heartRate, look: look, size: 20)
            }
            HStack(alignment: .center, spacing: 14) {
                LiveHero(attributes: attributes, state: state, look: look, size: 58)
                VStack(alignment: .leading, spacing: 7) {
                    Text(state.status).font(.subheadline).foregroundStyle(look.muted).lineLimit(2)
                    LiveProgress(state: state, look: look)
                }
            }
            if !state.recent.isEmpty { LiveSets(state: state, look: look) }
        }
        .foregroundStyle(look.ink)
        .padding(16)
        .background(alignment: .bottomTrailing) { LiveTexture(look: look) }
        .environment(\.trainingTheme, look.theme)
        .environment(\.colorScheme, look.scheme)
    }
}

/// One quiet signature per theme behind the lock screen card.
struct LiveTexture: View {
    let look: LiveLook

    var body: some View {
        switch look.theme.id {
        case .meetPoster:
            Halftone().frame(width: 120, height: 120).offset(x: 34, y: 40).opacity(0.35)
        case .thermal:
            RadialGradient(colors: [TrainingTheme.heat[3].opacity(0.38), .clear], center: .bottomLeading,
                           startRadius: 0, endRadius: 190)
        case .bumperPlate:
            HStack(spacing: 3) {
                ForEach(0..<4) { i in
                    RoundedRectangle(cornerRadius: 3).fill(TrainingTheme.plates[i]).frame(width: 7, height: CGFloat(46 - i * 8))
                }
            }.padding(14).opacity(0.5)
        case .forge, .wallTimer:
            EmptyView()
        }
    }
}

// MARK: - Dynamic Island

struct LiveIslandLeading: View {
    let attributes: WorkoutActivityAttributes
    let state: LiveState
    var body: some View {
        let look = LiveLook(state.theme, island: true)
        VStack(alignment: .leading, spacing: 0) {
            Text(state.heroLabel).font(.caption2).foregroundStyle(look.muted)
            LiveHero(attributes: attributes, state: state, look: look, size: 40)
        }
        .environment(\.trainingTheme, look.theme).environment(\.colorScheme, .dark)
    }
}

struct LiveIslandTrailing: View {
    let state: LiveState
    var body: some View {
        let look = LiveLook(state.theme, island: true)
        VStack(alignment: .trailing, spacing: 0) {
            Text("Heart").font(.caption2).foregroundStyle(look.muted)
            Text(state.heartRate.map(String.init) ?? "–").font(look.theme.figure(40)).foregroundStyle(look.heart)
                .lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityLabel(state.heartRate.map { "Heart rate \($0)" } ?? "Waiting for heart rate")
        }
        .environment(\.trainingTheme, look.theme).environment(\.colorScheme, .dark)
    }
}

struct LiveIslandCenter: View {
    let attributes: WorkoutActivityAttributes
    let state: LiveState
    var body: some View {
        VStack(spacing: 1) {
            Text(state.exercise ?? attributes.dayTitle).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(state.exercise == nil ? state.status : "Set \(state.setNumber)").font(.caption2).foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
        }.foregroundStyle(.white)
    }
}

struct LiveIslandBottom: View {
    let state: LiveState
    var body: some View {
        let look = LiveLook(state.theme, island: true)
        VStack(alignment: .leading, spacing: 6) {
            LiveProgress(state: state, look: look)
            if !state.recent.isEmpty { LiveSets(state: state, look: look) }
        }
        .environment(\.trainingTheme, look.theme).environment(\.colorScheme, .dark)
    }
}

struct LiveCompactLeading: View {
    let state: LiveState
    var body: some View {
        let look = LiveLook(state.theme, island: true)
        Group {
            if state.phase == .lifting || state.phase == .logging {
                Text("\(state.reps)").font(look.theme.figure(17)).displayInk().foregroundStyle(look.work)
            } else {
                Image(systemName: state.phase == .resting ? "timer" : "dumbbell.fill").foregroundStyle(look.work)
            }
        }
        .environment(\.trainingTheme, look.theme).environment(\.colorScheme, .dark)
    }
}

struct LiveCompactTrailing: View {
    let state: LiveState
    var body: some View {
        let look = LiveLook(state.theme, island: true)
        Group {
            if let range = state.restRange {
                Text(timerInterval: range, countsDown: true, showsHours: false)
                    .font(look.theme.figure(17)).displayInk(rest: true).foregroundStyle(look.rest)
                    .frame(width: 46, alignment: .trailing)
            } else {
                Text(state.heartRate.map(String.init) ?? "–").font(look.theme.figure(17)).foregroundStyle(look.heart)
            }
        }
        .monospacedDigit()
        .environment(\.trainingTheme, look.theme).environment(\.colorScheme, .dark)
    }
}

struct LiveMinimal: View {
    let state: LiveState
    var body: some View {
        let look = LiveLook(state.theme, island: true)
        Group {
            if let range = state.restRange {
                Text(timerInterval: range, countsDown: true, showsHours: false).font(look.theme.figure(12)).foregroundStyle(look.rest)
            } else if state.phase == .lifting {
                Text("\(state.reps)").font(look.theme.figure(16)).foregroundStyle(look.work)
            } else {
                Image(systemName: "dumbbell.fill").foregroundStyle(look.work)
            }
        }
        .monospacedDigit()
        .environment(\.trainingTheme, look.theme).environment(\.colorScheme, .dark)
    }
}
