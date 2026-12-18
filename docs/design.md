# WatchTrack design

The reference is the end of a loaded bar seen from the side, and the lifter's pencilled sets beside it. Make a training log you can read standing up, with your other hand still on the bar.

## Materials and type

| Token | Light | Dark and watch |
| --- | --- | --- |
| Chalk #F2F6FA | Page and reversed text | Primary text |
| Iron #17273C | Text and sleeve | Raised controls |
| Rubber #000000 | Deep cutouts | Page |
| Lapis #264EC7 | Action and load | Plate shadow |
| Powder #90CAFF | Reflected edge | Action and load |
| Saffron #FFC754 | Selected plate | Selected plate |

Use iron on saffron and powder, chalk on lapis. Keep the watch black and drop bright fills and live animation when dimmed. Use SF throughout. Heavy compressed figures (up to 66 pt on watch) and condensed, heavy day names (52 pt on phone) borrow the cast lettering of a plate. Bold 22 pt section names and regular 17 pt instructions follow Dynamic Type. Use proportional sentence case and align changing figures with tabular digits.

## Layout

The one signature is a **loaded sleeve**. Draw thick, bevelled plate edges threaded onto a shaft. On Today and in setup, each plate represents a day in order, with the active day picked out in yellow. During lifting a plate lands with each rep. In history, height records time per rep so you can see the slowdown. Give the value in words too.

Watch screens centre the current number over a thumb-sized action. Scroll for earlier sets and exits. Keep the name and heart rate near the top.

    Day 1       v      Barbell curl        Grind 42
    Arms               Set 2    137 bpm    27.5 kg  crown
    ==|#||=                 8              -   10 reps  +
    [Start]            ==||||||||=         [Save set]
    [Cardio]           [End set]           Rate effort

    Rest     126 bpm    Run     145 bpm     Arms
         1:21               3.42 km        18 sets
    Lift to start       5:20 /km           46 min
    [Skip rest]         [Pause] [End]      [Done]

Phone pages start on one left edge and give loads a common right edge. Progress opens on the exercises, with comparable shapes and a direct route to a full-width trace.

    Progress                     [filter]
    [ Lifting            Cardio         ]
    Barbell curl        __/---/     30 kg
    Hammer curl         _/----/     15 kg

    Barbell curl
    Last 30 days vs previous 30
    Estimated max up 8%.
    Same weights, 9 points less grind.
    Top weight                      30 kg
                    o----o        o
          o----o---/      o------/
    Oct             Nov             Dec
    Grind at 25 kg                     38

## Review before implementation

I dropped a circular rest gauge because it repeated the countdown and looked like an activity ring. I replaced a row of monthly statistic tiles with exercise rows and the actual matched-load comparison. A row of identical pills would lose the physical reference, so the sleeve has a shoulder, a turned end and distinct plate rims. I cut the planned knurl texture. Numbers and the selected plate need the contrast in gym glare. No gradients, slogan, decorative rules, or ambient motion. The set is the only place a number moves, and Reduce Motion keeps it still.

## Second pass critique and plan

The first Today capture spends nearly a fifth of the screen on a title and a lonely calendar icon. The floating sleeve earns its space, but the day number offers no way to move along the split. The five newer cardio names would collapse in the old three-button row. Put the date in the navigation bar, let the sleeve and lift name own the top, and turn the day order into a selectable strip. Keep starting a workout above every reminder. Put the due check-in directly below the actions. During a set the entire agenda gives way to the live controls.

In the Progress capture the miniature staircases look the same despite very different weights. “Less grind” hides how much easier the weight got. Replace each miniature with the actual two changes, keep the latest top load aligned, and give an exercise its full traces. Use 30-day windows consistently. Remove extra chevrons and put the precise date beside the selected reading. Store training bests under Progress, with links back from individual lifts and runs. Give Body its own tab for weigh-ins, photos and comparison. Keep History chronological and Settings separate.

    Today      Fri 18 Dec       Progress           Records
    Arms           ==|#||=      [Lifting] [Cardio] [Steps]
    Arms  Chest & back  Legs    Barbell curl         32.5 kg
    [ Start on watch     ]      +5 kg    23 pts less grind
    [Log on iPhone] [Cardio]    Hammer curl          17.5 kg
    Weigh-in due      Log       ...
    Exercise     Last top set

    Body            Weigh in    Front, relaxed       Compare
    [Measurements] [Photos]     [Side by side] [Overlay]
    Weight          79.6 kg     20 Oct              16 Dec
    o--o--o__/                  +-----------+------------+
    +0.17 kg per week           |           |            |
    Height 178 cm    BMI 25.1   |           |            |
    Previous check-ins          +-----------+------------+
                                78.5 kg            79.6 kg

The first History view repeats the grind score and gives every signal the same emphasis. Keep the sleeve as a rep trace, identify the slowest rep in words, and give the strongest signal priority. In the dark live log the discard action looks like a label and sits too close to Save. Make it an explicit, confirmed action. Use clear numeric changes and a single haptic for a new best. No confetti. At accessibility sizes stack labels and values, keep the controls reachable and supply audible chart summaries. On watch keep the Crown focused on one number per screen and reduce movement in always-on mode.

Photos need space and trust. Group poses by check-in, show the exact dates and nearest weights, and keep comparisons the same size. Explain restricted access before offering cleanup, keep originals in Photos by default, and request each permission when the lifter chooses its feature. A guided session advances only after Keep. A self-timer and the previous pose help a solo lifter reproduce the framing.

## Simulator review

The first pass through the new screens clipped the date to a weekday and left just one treadmill option visible above the sheet edge. The date now occupies the inline title, and the activity list opens at full height. The split strip carries the day numbers, so the heading can give its full width to the name and the loaded sleeve. I removed the extra arrows by the planned lifts and kept the right edge for the last set.

The two comparison modes use the same dates and weights. The opacity control sits above the overlay so it stays reachable with tall photos. Comparison frames follow the source proportions. The Photos examples use the stock simulator library, with two mock check-in dates assigned to local links. The camera and video captures show the simulator fallback. The camera interface stays dark in both appearances.

The paired images in [screenshots](screenshots/) use the screen name followed by `-light` or `-dark`. The `-ax` pairs use accessibility extra large. The 7-day and 30-day captures use labelled sample counts. The empty Steps screen uses the simulator's Health response. The mirror screens use simulated watch snapshots. The iPhone log and rest screens come from saving sets in the simulator.

For a repeatable review in a Debug simulator, launch with `-demoData` once. Open `-photos -sampleLibrary` with Photos access and an empty timeline to link up to six sample images. Use `-compare`, `-overlay`, `-records`, `-bests` or `-record` to check the detail views. Use `-steps -sampleSteps` or `-steps30 -sampleSteps` on a simulator with no step readings. Watch previews target the 205 × 251 pt Ultra screen.
