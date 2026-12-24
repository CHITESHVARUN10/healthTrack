import SwiftUI
import WatchTrackKit

// Live Activity views. They take plain values rather than an ActivityViewContext so the app's debug
// review screen can draw exactly the same views for screenshots.

typealias LiveState = WorkoutActivityAttributes.ContentState

/// The colours a theme uses on the lock screen card (`island` = false) or inside the always-black Dynamic Island.
struct LiveLook {
    let theme: TrainingTheme
    let background: Color
    let ink: Color
    let muted: Color
    let work: Color
    let rest: Color
    let heart: Color
    let scheme: ColorScheme

    init(_ id: AppTheme, island: Bool = false) {
        let style = TrainingTheme(id)
        theme = style
        background = island ? .black : style.page(.dark)
        ink = style.ink(.dark)
        work = style.action
        rest = id == .imprint ? TrainingTheme.cyan : TrainingTheme.mint
        heart = style.heart
        scheme = .dark
        muted = ink.opacity(0.72)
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
                    .foregroundStyle(look.rest)
                    .frame(width: size * 2.15, alignment: .leading)
            } else if state.phase == .lifting || state.phase == .logging {
                Text("\(state.reps)")
                    .font(look.theme.figure(size))
                    .foregroundStyle(look.work)
            } else if state.phase == .finished {
                Text(WorkoutFormat.time((state.endedAt ?? .now).timeIntervalSince(attributes.startedAt)))
                    .font(look.theme.figure(size * 0.62))
                    .foregroundStyle(look.ink)
            } else {
                Text(timerInterval: attributes.startedAt...Date.distantFuture, countsDown: false, showsHours: true)
                    .font(look.theme.figure(size * 0.62))
                    .foregroundStyle(look.ink)
                    .frame(width: size * 2.4, alignment: .leading)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.6).monospacedDigit()
    }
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
            TrainingMarks(values: Array(repeating: 1, count: state.reps))
                .frame(maxWidth: WatchTheme.barWidth).frame(height: WatchTheme.sleeve)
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
                chip(newest && state.records > 0 ? "\(set)  best" : set, newest: newest)
            }
        }
        .font(.caption.weight(.bold)).monospacedDigit().lineLimit(1)
    }

    private func chip(_ text: String, newest: Bool) -> some View {
        let best = newest && state.records > 0
        return Text(text).padding(.horizontal, 7).padding(.vertical, 3)
            .foregroundStyle(best ? TrainingTheme.midnight : look.ink)
            .background(best ? look.work : look.work.opacity(0.18),
                        in: RoundedRectangle(cornerRadius: look.theme.corner))
    }
}

extension LiveState {
    var headline: String {
        if phase == .finished { return "Workout done" }
        guard let exercise else { return "Choosing exercise" }
        return phase == .ready || phase == .choosing ? exercise : "\(exercise), set \(setNumber)"
    }

    var status: String {
        switch phase {
        case .choosing: "\(exercisesDone) of \(max(exercisesPlanned, exercisesDone)) exercises done"
        case .ready: "Lift to start set \(setNumber)"
        case .lifting: "Counting reps on your watch"
        case .logging: "Confirm the weight on your watch"
        case .resting: "Rest. Lift again to start set \(setNumber)"
        case .finished: exercisesDone == 1 ? "1 exercise logged" : "\(exercisesDone) exercises logged"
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
        .background(alignment: .bottomTrailing) { LiveTexture(look: look, state: state) }
        .environment(\.trainingTheme, look.theme)
        .environment(\.colorScheme, look.scheme)
    }
}

/// One quiet signature per theme behind the lock screen card.
struct LiveTexture: View {
    let look: LiveLook
    let state: LiveState

    var body: some View {
        switch look.theme.id {
        case .imprint:
            Group {
                if state.phase == .resting {
                    RestRipple(fraction: 0.8, reps: state.previousReps ?? 0)
                } else {
                    ImprintBloom(count: state.reps)
                }
            }.frame(width: 135, height: 135).offset(x: 35, y: 32).opacity(0.32)
        case .switchback:
            TrailScene(progress: Double(state.reps) / Double(max(1, state.previousReps ?? 10)), camp: state.phase == .resting)
                .frame(width: 150, height: 126).opacity(0.32)
                .mask(LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing))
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
                Text("\(state.reps)").font(look.theme.figure(17)).foregroundStyle(look.work)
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
                    .font(look.theme.figure(17)).foregroundStyle(look.rest)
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
