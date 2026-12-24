# Learned burn lab

A test area for the Learned smart adjustment. Nothing here is part of the app.

`LearnedBurnEngineTest.swift` is the best version found (2026-12-24). It changes four things in `LearnedBurnEngine`:

1. **Calories per pound come from body fat** (Deurenberg, then Forbes), mixed 75/25 with 3,250. Needs height, age and sex.
2. **Burn follows food**: 20% of a change in usual intake (14-day average) shows up in burn.
3. **The first guess is held a bit more loosely** (300 instead of 250).
4. **The margin is 1.7 times wider**, so it covers the truth about 90% of the time on made-up people.

1 and 2 must go in together. On the real log, 1 alone makes the later months worse, and 2 alone doesn't help overall.

## Results (error in calories a day, lower is better)

| | Current | Test |
|---|---|---|
| 600 made-up people, after day 90 | 131 | 113 |
| Real log, next 28 days | 171 | 149 |
| Real log, next 42 days | 150 | 125 |

Scale noise alone gives about 150 (28 days) and 88 (42 days) on the real log, so zero isn't reachable there.
These count a pound as 2,900 calories when judging. At 3,250 the gain is smaller: 174 -> 161 and 146 -> 129.

**All of the real-log gain comes from the spring cut.** From June 25 on, the test version is about the same or slightly worse
(28 days: 155 -> 159, 42 days: 113 -> 117; Weekly is 183 and 147 on those days).

One log has few independent stretches: the chance that the gain is real is about 87-90% from the log alone.
It is slightly worse if a pound really is worth 3,250 or more (110 -> 115), or if the current engine's beliefs are all exactly right (75 -> 87).

## Tried and left out

Weigh-in time (predicts weigh-ins well, barely moves burn), carbs, sodium, weekday, slow water, heavier-tailed scale noise,
skipping half-logged days, learning activity share, blending fast and slow learners, surprise-driven speed, straight-line fits,
and a 500-way search over 17 settings (about 2% better on made-up people, nothing on the real log).

## Running it

    export LAB_TMP=some/temp/folder
    python3 validate.py export.json        # final test (10 s)
    python3 search.py export.json 1        # random search with a new seed
    python3 joint.py export.json           # the two main changes against each other
    python3 parity.py export.json compiled-engine [new]   # Python/C against Swift

Build an engine for `parity.py` with `swiftc -O -o out Engine.swift main.swift` (`main.swift` is `swift_main.swift`; add `-DTEST` for the test version).
`filter.c` with default settings is the app's engine. The export stays outside the repo.
