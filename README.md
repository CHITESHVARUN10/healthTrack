# WatchTrack

A gym tracker for Apple Watch Ultra 2 and iPhone. The watch counts your reps from wrist motion,
notices on its own when a set is over, asks for the weight, and measures how hard each set was
from your heart rate and how your reps slowed down. The iPhone shows month-over-month progress per
exercise, covering strength, endurance and recovery, and can do everything the watch can, live.

## Running it

1. `brew install xcodegen` (already installed here), then `xcodegen generate` in this folder.
2. Open `WatchTrack.xcodeproj`. On both targets (WatchTrack and WatchTrackWatch) set your Team under
   *Signing & Capabilities*, and change the bundle IDs (`com.watchtrack.app`,
   `com.watchtrack.app.watchkitapp`) to ones you own. Keep the watch ID as `<phone ID>.watchkitapp`
   and update `WKCompanionAppBundleIdentifier` in `project.yml` to match.
3. Run the **WatchTrack** scheme on your iPhone. The watch app installs with it. Heart rate, motion
   and GPS need real hardware; the simulator only shows the UI.

Core tests (rep detection, effort score, progress maths, sync) run on the Mac:

```sh
cd Packages/WatchTrackKit && swift test
```

## Where the data lives (and why not MongoDB)

```
 Apple Watch                                   iPhone
┌──────────────────────────┐                 ┌──────────────────────────┐
│ SwiftData (SQLite) store │                 │ SwiftData (SQLite) store │
│  splits, sessions, sets, │  WatchConnectivity │  same schema             │
│  cardio                  │ ◀──────────────▶ │                          │
│                          │  transferUserInfo │  Progress charts,        │
│ HealthKit workout session│  (queued, survives│  history, split setup    │
│  heart rate, energy, GPS │   out-of-range)   │                          │
│ CoreMotion 50 Hz         │                 │                          │
│  → RepDetector           │  Live channel:  │ LiveWorkoutMirror        │
│ StrengthWorkoutController│ ◀──────────────▶ │  shows the set live,     │
│  (the single authority   │  HealthKit       │  sends weights back      │
│   while lifting)         │  mirrored session│                          │
└──────────────────────────┘                 └──────────────────────────┘
```

- **Yes, SQLite runs on the watch.** SwiftData is Apple's layer over SQLite and works on watchOS,
  so the watch keeps its own complete copy of your data. It needs no phone in the gym and no internet.
- **The two devices sync directly.** Every saved split, session or run is sent as a whole record
  with an `updatedAt` stamp; the newer copy wins. `transferUserInfo` queues the record if the other
  device is asleep or away and delivers it later.
- **Live control from the phone** uses HealthKit's mirrored workout session (watchOS 10+/iOS 17+).
  It wakes the phone app in the background while you lift. The watch broadcasts a snapshot after
  every change and the phone sends commands back, such as "log this set at 30 kg × 10". The watch
  is the only authority, so the two screens can't disagree.
- **No server, so no MongoDB.** A hosted database would add an account, a network dependency in
  the gym, and a monthly bill, and nothing here needs it. If you later want a cloud backup or a web
  dashboard, the natural next step is CloudKit (free, private to your Apple ID). The `SyncItem`
  records are plain Codable JSON, so pushing them to MongoDB Atlas or any API later is
  straightforward too.

## How the watch reads effort

**Rep counting** (`Packages/WatchTrackKit/Sources/WatchTrackKit/Motion/RepDetector.swift`)
- Curls, pushdowns, extensions and raises swing the forearm, which rotates the gravity vector the
  watch feels. Twice a second the detector finds the axis gravity swings along (PCA over 4 s) and
  turns the motion into one clean wave per rep.
- Presses, rows and squats move the wrist without much tilt. For those it switches to vertical
  travel: acceleration along gravity, double-integrated with a leak so it settles back to zero.
- Thresholds adapt to the movement's size. A rep is counted when the wrist returns to where it
  started, and you get a haptic tick on each rep.
- When reps stop for about 3.5 s, the set ends by itself and the weight prompt appears.
- During rest, two reps in a row start the next set hands-free.

**The grind score, 0–100** (`Analytics/Effort.swift`) blends five signals:

| Signal | What it measures | Weight |
|---|---|---|
| Heart load | Peak heart rate as a share of your heart-rate reserve (Karvonen) | 30 % |
| Heart rise | How far the heart climbed during the set | 10 % |
| Slowdown | Last two reps vs first two reps. Reps slow as you near failure, the same idea velocity-based-training coaches use | 30 % |
| Range loss | The last reps moving less than the first ones (half reps) | 15 % |
| Shake | High-frequency tremor rising at the end of the set | 15 % |

Missing signals are left out and the weights rescaled. A leg press has no wrist motion, for
example, so it is scored on heart rate only.

**Heart-rate recovery** is measured 60 s after each set: peak bpm minus bpm a minute later.
Faster recovery means better conditioning.

**Monthly verdict** (`Analytics/Progress.swift`), per exercise, the last 30 days vs the 30 before:
- **Strength:** best estimated 1RM (Epley).
- **Endurance:** grind per rep at the *same* weight. Lower means the same load now costs you less.
- **Recovery:** bpm recovered after a set.

**Weight suggestion** (`LoadAdvisor`):
- The first set starts at last session's top weight.
- It adds 2.5 kg if every set at that weight scored a grind under 45 for 8+ reps.
- After a set with a grind of 85+, it drops one step.

## Body, photos, records, steps

**Weigh-ins** (`BodyLog`, `CheckInSchedule`, `iOSApp/Services/BodyTracker.swift`)
- Height is asked once, until you enter it. You can change it later.
- Weight is asked every 7 days by default; set 14 in Settings for every two weeks.
- On the due day you get a notification at your chosen hour. It repeats every day until you log a
  weight, then the clock restarts from that weigh-in.
- Weight is stored in kg and written to Apple Health. If a smart scale already put a newer weight
  in Health, the app offers to use it instead of asking you to type it.

**Progress photos and videos** (`ProgressMedia`, `iOSApp/Services/MediaLibrary.swift`, `PoseCamera.swift`)
- A guided check-in walks through front, side, back and two flexed poses.
- The camera can show last time's photo of the same pose as a faint ghost, so the framing matches
  week to week.
- Files are saved in Photos, in a *WatchTrack* album. The app's database keeps only the Photos
  identifier, the pose, the date and your body weight at the time.
- If you delete a photo or video in Photos, the app notices (on launch and live) and marks the
  entry as missing instead of crashing or showing a blank. You can then remove those entries.
- Videos work the same way, and can be attached to a PR as proof of the lift.

**Personal records** (`RecordRules`, `RecordKeeper`)
- Checked automatically after every set:
  - heaviest weight
  - best estimated 1RM
  - biggest set (weight × reps)
  - most reps at the same weight or heavier
- Checked after every walk or run:
  - longest distance
  - fastest pace over 1 km or more
  - top sprint speed
- The first time you do an exercise only sets a baseline, so you aren't flooded with "PRs".
- Beating a record gives a double haptic on the watch and appears on the phone live.
- Every record is kept as history, so you can see each step up.
- You can also enter a PR by hand, for example from a competition.

**Steps**
- Everyday walking, not only workouts, comes from Apple Health, where the watch already counts
  steps all day. The app reads daily steps and walking distance rather than counting them twice.

## Project layout

```
project.yml                     xcodegen spec (iOS app + embedded watchOS app)
Packages/WatchTrackKit/         shared core, unit-tested on macOS
  Domain/        exercises, split templates, profile, enums
  Persistence/   SwiftData models, sync records, SessionWriter, TrainingQueries, LoadAdvisor
  Analytics/     grind score, 1RM, progress verdicts, split scheduler
  Motion/        RepDetector
  Live/          LiveSnapshot / LiveCommand protocol
  Sync/          SyncEngine (WatchConnectivity), HealthService
WatchApp/
  Engine/        StrengthWorkoutController, CardioWorkoutController, MotionTracker, Haptics
  Views/         watch UI
iOSApp/
  Live/          LiveWorkoutMirror (mirrored HealthKit session)
  Views/         phone UI
```

## Known limits and next steps

- The watch only feels the arm it is on. For single-arm work, do the watch arm first or correct
  the rep count when logging. The detected count is kept separately so the detector can be tuned
  against what you confirmed.
- Machines where the wrist is still (leg press, leg curl, planks) need a tap on Start set / End set.
- Rep thresholds are hand-tuned on synthetic motion. They need a week of real sets to calibrate;
  logging `detectedReps` next to your confirmed `reps` exists for that.
- Ideas for later:
  - Action-button start via App Intents
  - CloudKit backup
  - Recognising the exercise automatically from motion (Core ML on 100 Hz+ data from
    `CMBatchedSensorManager`)
  - Rest-timer complications

## Themes

Choose **Imprint** or **Switchback** in iPhone Settings. Open **Appearance** in Imprint or **Theme** in Switchback. The watch and Live Activity follow the iPhone. New profiles and profiles with a retired theme use Imprint. An existing Switchback selection is preserved.

| Theme | Idea |
|---|---|
| Imprint | Each timed rep draws a petal. Tap one on iPhone to inspect its duration. Rest unwinds the print into a ripple. |
| Switchback | Each rep moves the hiker toward a flag. The previous set in the exercise sets the distance, starting at 10 reps. Rest moves to the campfire. |

Imprint shows up to 24 petals at a time. Longer sets keep the full count, and the iPhone can page through the timed reps. Switchback's flag is a visual reference only. Continue lifting past it as usual. On a run or walk, each kilometre starts a fresh climb.

See the [Imprint simulator gallery](docs/screenshots/themes/Imprint.md) for iPhone and both watch sizes.

In Imprint, select a lift on Today to see its previous top set. Tap the center print for progress. During a mirrored workout, the top-left chevron shows or hides the tab bar. On the watch, tap the exercise on Today to change the first lift. Tap a weight or rep count to adjust it with the Digital Crown.

Tap or drag across a trend to inspect a reading. Steps uses the distance Health recorded on the selected day. **Compare sets** appears for two workouts in the last 60 days with the same weight and rep count and complete rep timings for up to 24 reps. Tap a pair of bars to highlight that rep in both prints.

The shared drawing code is in `Design/WorkoutArt.swift`. Tokens live in `Design/TrainingTheme.swift`, and per-theme marks (rep progress, charts, day marks) in `Design/TrainingMarks.swift`. Exercise charts use `TrendPlot` in `iOSApp/Views/ProgressScreen.swift`. The Imprint curves and step bars are drawn in `iOSApp/Views/ImprintCharts.swift`. The fonts are open-licence (OFL) and bundled in `Design/Fonts`. The Medium, SemiBold and Bold files are static instances of the Manrope font embedded in the Imprint prototype. Mockups are in `docs/themes/`, and simulator captures of every theme are in `docs/screenshots/themes/`.

Debug builds accept `-reviewTheme imprint` and `-reviewTheme switchback`.

## Live Activity

While a workout runs on the watch, the iPhone shows a Live Activity on the lock screen and in the Dynamic Island. It shows the exercise and set, live reps, a rest countdown with a draining bar, heart rate, the last few sets, and a "best" badge when a set beats a record. It's drawn in the theme chosen in Settings.

- **Files:** `Shared/WorkoutActivity.swift` holds the attributes and state, and maps a `LiveSnapshot` to activity state. `Shared/WorkoutActivityViews.swift` holds the views. `LiveActivity/` is the widget extension (`WatchTrackLive`). `iOSApp/Live/LiveActivityController.swift` starts, updates and ends the activity from watch snapshots.
- **Updates:** rep and phase changes go out immediately; heart-rate-only changes are sent at most every 5 s. The rest countdown uses system timer text, so it ticks without updates. If the watch goes quiet, iOS marks the card stale.
- **Limit:** iOS only lets an app *start* a Live Activity from the foreground, and there is no push server. The card therefore appears when you use Start on watch from the iPhone, or the first time you open the app during a watch workout. After that it updates in the background and ends with the workout. It stays on the lock screen for 5 minutes after the workout ends.
- **Debug:** `-liveReview -reviewTheme <id>` draws every layout in-app (`docs/screenshots/live/`). Add `-liveActivity` to also start a sample activity.

