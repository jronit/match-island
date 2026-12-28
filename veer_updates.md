# Match Island session updates

December 27, 2026

This session changed when Spotify appears, how scores fit around the notch, and where to configure each feature. The app was rebuilt and restarted with the new Settings window open.

## Spotify playback

- Paused music stays visible for **two minutes** by default. Resuming playback restores Spotify automatically.
- Under **Music → Hide Paused Spotify**, choose **Immediately** or a delay of **1, 2, 5, 10, 15, 30, or 60 minutes**. Choose Immediately to show controls only during playback.
- The delay starts when the app first observes a pause. Repeated playback checks leave the deadline unchanged. Changing the delay during a pause applies it to the elapsed pause time.
- When the delay expires, the compact controls and expanded player disappear. The left side of the notch becomes available for scores.
- The pause setting moved from General to Music during the sidebar redesign. Turning off **Show Spotify** stops playback monitoring and hides the player without pausing Spotify itself.

## Compact notch

The previous **Scores on the Right** setting was removed. Score placement now depends on whether Spotify is visible, including during the pause delay.

| Games available to show | Left side when Spotify is hidden | Right side when Spotify is hidden |
| --- | --- | --- |
| One | Home logo and score | Away score and logo |
| Two | First matchup | Second matchup |
| Three or more | First selected matchup | Second selected matchup |

- Manual stars take priority. Games explicitly removed from the bar stay out of automatic selection under the existing star rules.
- When more games qualify than there are open spots, the app fills those spots with the games furthest through regulation. Ties retain the existing order.
- Progress is an estimate based on elapsed soccer minutes, baseball innings and half-innings, or the period and remaining clock in basketball, football, and hockey. Extra periods can move a game ahead of regulation games.
- While Spotify is visible, controls stay on the left and up to two scores appear on the right. A coding agent awaiting an answer can take the second score’s place.

## Hover dashboard

- One game spans the full width. Multiple games appear in **two columns**, with an unpaired final game on the left.
- Each matchup shows team logos and scores around a centered clock or game status. Thin dividers separate games and rows.
- Each game retains its own star, close button, detail view, and recent scoring plays. A recent score can move its game to the first position.
- Row height follows the taller game in each pair, including expanded plays. The dashboard scrolls when space runs out. Long play descriptions can truncate in narrow columns.

## Settings sidebar

Each feature page starts with its main switch. **General** is the last sidebar item. Feature preferences persist across launches.

| Page | Controls and behavior |
| --- | --- |
| Games | Switch between the schedule, Following, and Score Alerts. Turning Games off stops live and upcoming updates, clears scores and alerts, and preserves follows and preferences. |
| Music | Show Spotify and choose the pause delay. |
| Meetings | Enable meetings, connect calendars, select accounts and calendars, and configure countdowns, event handling, and Do Not Disturb exceptions. Turning meetings off closes the agenda and withdraws meeting alerts. |
| Volume & Brightness | Enable notch indicators and request macOS Accessibility access when needed. |
| Headphones & Battery | Show connected headphones and low-battery notices. Turning this off clears queued device notices and dismisses the current device indicator. |
| Timers | Show timers and focus sessions. Existing countdowns continue while hidden, with alerts and completion sounds suppressed. |
| Shelf | Enable the Shelf and configure Clipboard History. Turning the Shelf off closes it, blocks drops, and pauses clipboard monitoring while preserving the history preference. |
| Mirror | Enable the camera preview tool. Turning it off closes an open mirror. |
| Coding Agents | Enable job updates, approval requests, and completion alerts. Turning this off stops the listener, releases pending replies, and clears displayed jobs. |
| Do Not Disturb | Turn quiet mode on or off, choose a duration, and allow meeting alerts. |
| General | Show or hide the island, configure launch at login, reveal the app in Finder, or quit. |

## Documentation and verification

- Updated `README.md` with the new settings paths, score placement, and hover layout.
- Updated dashboard and game navigation tests, added `Tests/SettingsTests.swift` to the default test runner, and adjusted the test harness for Spotify pause checks. The timer interaction test now targets the minutes field more precisely.
- Rebuilt and signed the local app at `dist/Build.noindex/Match Island.app`. Restarted it to load the updated executable.

| Test suite | Checks passed |
| --- | ---: |
| IslandTests | 238 |
| HoverTests | 48 |
| AgentTests | 39 |
| ShelfTests | 85 |
| CoreTests | 83 |
| SettingsTests | 10 |
| **Total** | **503** |

The dashboard suite passed on retry after the simulated timer click was corrected. The settings suite ran separately with isolated preferences. Rendered previews confirmed the two- and three-game layouts, including three-digit scores and expanded recent plays.

**Verification limits.** GameTests could not run because the saved ESPN fixtures were missing. The settings previews did not capture the native sidebar clearly, and macOS permissions blocked direct visual inspection of the live sidebar.
