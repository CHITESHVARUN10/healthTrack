# WatchTrack

Track strength workouts and cardio on Apple Watch and iPhone. The watch counts reps from wrist motion and times your rest. Use the phone to plan training days, adjust a live set or review your progress.

<p>
  <img src="docs/screenshots/themes/watch-imprint-live.png" width="160" alt="Eight reps counted during a barbell curl">
  <img src="docs/screenshots/themes/watch-imprint-log.png" width="160" alt="Confirming the weight and reps for a set">
  <img src="docs/screenshots/themes/watch-imprint-run.png" width="160" alt="Distance, pace and heart rate during a run">
</p>

[See the iPhone and watch screens](docs/screenshots/themes/Imprint.md) · [Browse the watch gallery](docs/screenshots/watch/README.md)

## Your first workout

1. **Plan a day.** On iPhone, open **Settings → Training split**. Pick a template or build your own. You can also start a free session.
2. **Choose your first lift.** Start from the watch or tap **Start on Watch** on iPhone. Use **Log on iPhone** for manual tracking.
3. **Find another exercise.** During a planned workout, **Browse exercises** opens on the day's muscles. A leg day includes quads, hamstrings, glutes and calves. Open **All exercises** on iPhone or **All muscles** on the watch to go beyond the plan.
4. **Confirm each set.** Check the weight and reps before saving. In Imprint, tap either value on the watch and turn the Digital Crown to adjust it. Swipe down for workout controls or up for set history.

The watch senses the arm wearing it. For a single-arm lift, start with that arm and check the count. For movements with little wrist motion, such as leg presses, use **Start set** and **End set**, then enter reps.

## What to explore

| Area | What you can do |
| --- | --- |
| Progress | Compare lifting trends across two 30-day periods, inspect cardio pace and distance, or tap a day to see steps and walking distance. |
| History | Review saved sets, maps of walks and runs, and sprint intervals. Check personal records or add one by hand. |
| Body | Log weigh-ins and tape measurements, set reminders and compare progress photos. |
| Settings | Choose units, rest time and a theme. Imprint draws each timed rep as a petal. Switchback moves a hiker up a trail. |

**Grind** estimates set difficulty on a 0–100 scale using available heart rate and motion data, plus your optional effort rating. Compare sets at the same weight to see how effort changes.

## Data and sync

Each device saves workouts locally with SwiftData. You can train away from your phone. WatchConnectivity queues saved changes until the devices reconnect.

HealthKit mirrors a live strength workout to iPhone. Open the phone app during the workout to start the Lock Screen Live Activity. Steps and walking distance come from Apple Health. Photos and videos stay in the **WatchTrack** album in Photos.

## Build and test

Use Xcode with the iOS 26 and watchOS 26 SDKs or newer. The project uses Swift 6 and XcodeGen.

```sh
brew install xcodegen
xcodegen generate
open WatchTrack.xcodeproj
```

For device builds, set your development team and unique bundle IDs in [project.yml](project.yml), then regenerate the project. Use the iPhone app ID as the prefix for the watch and Live Activity IDs. Set `WKCompanionAppBundleIdentifier` to the iPhone app ID.

Run the **WatchTrack** scheme on your paired iPhone. Use physical devices to test wrist motion, heart rate and GPS.

Run the shared tests on macOS from the repository root.

```sh
swift test --package-path Packages/WatchTrackKit
```

<details>
<summary>Simulator previews and source guide</summary>

Add launch arguments to a Debug scheme to explore sample data.

| Target | Arguments |
| --- | --- |
| iPhone | `-demoData -sampleSteps -progress -reviewTheme imprint` |
| Apple Watch | `-watchSample leg-browser -reviewTheme imprint` |
| Live Activity layouts on iPhone | `-liveReview -reviewTheme switchback` |

Use a test simulator for `-demoData` because it saves sample workouts. The [watch gallery](docs/screenshots/watch/README.md) lists more sample names.

- [WatchTrackKit](Packages/WatchTrackKit/Sources/WatchTrackKit) contains the exercise catalog, rep detection, analytics, persistence and sync.
- [WatchApp](WatchApp) and [iOSApp](iOSApp) contain the SwiftUI apps and workout controllers.
- [Design](Design) contains shared artwork, fonts and themes.
- [Shared](Shared) and [LiveActivity](LiveActivity) contain the Live Activity views and widget extension.

</details>
