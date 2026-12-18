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
