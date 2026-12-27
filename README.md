# Matchday

A Mac app for following Premier League and Champions League matches live, and replaying finished ones.

    ./scripts/build-app.sh
    open "dist/Matchday.app"
    swift test

## Data

- **Matches, commentary, stats, tables:** ESPN's public feed. It is unofficial and undocumented, so it
  can change without notice. Live matches refresh every 8 seconds.
- **Tracking tab:** [SkillCorner Open Data](https://github.com/SkillCorner/opendata) (MIT), A-League 2024/25.
  About 90 MB per match, kept in `~/Library/Caches/Matchday`.

## Things learned about the ESPN feed

- Positions run towards the goal the acting team attacks, left wing at y = 100. Matches up to spring 2026
  use 0...1 from the opposite corner, and their foul positions are unreliable, so only shots are drawn.
- Team names in commentary text differ from the feed's own names; scores are counted from goal events.
- Own goals are credited to the team that benefits. Period 5 is the penalty shootout.
- The official foul count includes handballs. A few matches still differ by one.
- For offsides, the listed participant is the passer; the player caught is only named in the text.

## Layout

- `Sources/MatchdayCore`: feed parsing, match state at any moment (`MatchDetail`), live polling and
  replay (`MatchEngine`), tracking (`TrackingEngine`)
- `Sources/Matchday`: the SwiftUI interface
