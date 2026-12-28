# Match Island session updates

December 27–28, 2026

The notch now adapts to live activity, remembers how much detail to show, and supports short questions through Quick Ask. The sections below describe the current behavior after both days of changes.

## Spotify playback

- Paused music stays visible for **two minutes** by default. Resuming playback restores Spotify automatically.
- Under **Music → Hide Paused Spotify**, choose **Immediately** or a delay of **1, 2, 5, 10, 15, 30, or 60 minutes**. Choose Immediately to show controls only during playback.
- The delay starts when the app first observes a pause. Repeated playback checks leave the deadline unchanged. Changing the delay during a pause applies it to the elapsed pause time.
- When the delay expires, the compact controls and expanded player disappear. The left side of the notch becomes available for scores.
- The pause setting moved from General to Music during the sidebar redesign. Turning off **Show Spotify** stops playback monitoring and hides the player without pausing Spotify itself.
- When Spotify is the only item, the compact notch shows artwork on the left and **Play/Pause** and **Next Track** on the right. Hovering directly over the playback buttons keeps them accessible without opening the dashboard.
- In the expanded player, click to seek or drag to preview a position. Releasing the pointer commits the seek, even after the timeline redraws. Accessibility controls also support seeking.
- The scrubber grew from 16 to 24 points high. The timeline thickens over exactly the area where a click or drag can begin. A press outside that area leaves playback unchanged. Once a drag starts, it can continue beyond the bar and stops at the start or end of the track.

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
- When Spotify shares the notch with other activity, music controls stay on the left and up to two scores appear on the right. A coding agent awaiting an answer can take the second score’s place.

## Hover dashboard

### Active items and full dashboard

- When there is activity, the initial view shows playing music, live games, current meetings, unfinished jobs and active timer sessions. A paused track can still appear in the full dashboard until the Spotify pause delay expires.
- The **upper-left arrow** points down to reveal all features and up to return to active items. It replaces the labeled button that previously occupied a separate row at the bottom.
- The full view adds upcoming games and calendar events, available battery information, tools, hidden items and Quick Ask. The next game can appear alongside live scores.
- **Sports** moved from beside Settings to the left-hand tools group, between Calendar and Timer when both are visible. Settings and Power remain on the right.
- With nothing active, hovering opens the full dashboard automatically. The arrow disappears until activity resumes. The app remembers the last manual choice across collapses and restarts. Temporary expansion for an alert or Shelf drag leaves that choice intact.
- The dashboard adjusts its height to the visible sections. Content starts four points lower, and the arrow, **Do Not Disturb** and **Pin** each have a 36-point-wide target spanning the header height. Hover and click use the same rectangle. The open panel sits above menu bar icons to reduce intercepted clicks.
- **General → Show Idle Indent** is on by default. Turn it off to hide the idle indicator and open the dashboard only inside the notch. Displays without a camera cutout use a small area at the top center. The setting persists across restarts. Active controls and alerts remain visible.

### Game layout

- One game spans the full width. Multiple games appear in **two columns**, with an unpaired final game on the left.
- Each matchup shows team logos and scores around a centered clock or game status. Thin dividers separate games and rows.
- Each game retains its own star, close button, detail view, and recent scoring plays. A recent score can move its game to the first position.
- Row height follows the taller game in each pair, including expanded plays. The dashboard scrolls when space runs out. Long play descriptions can truncate in narrow columns.

## Menu bar and settings sidebar

Removed **Replay Arsenal Goal** and its **⌘R** shortcut from the menu bar. The demo remains available under **Settings → Games → Score Alerts**.

Each feature page starts with its main switch. **General** is the last sidebar item. Feature preferences persist across launches.

| Page | Controls and behavior |
| --- | --- |
| Games | Switch between the schedule, Following, and Score Alerts. Turning Games off stops live and upcoming updates, clears scores and alerts, and preserves follows and preferences. |
| Music | Show Spotify and choose the pause delay. |
| Meetings | Enable meetings, connect calendars, select accounts and calendars, and configure countdowns, event handling, and Do Not Disturb exceptions. Turning meetings off closes the agenda and withdraws meeting alerts. |
| Quick Ask | Show or hide the question box, select a provider and model, and manage sign-in or API keys. |
| Volume & Brightness | Enable notch indicators and request macOS Accessibility access when needed. |
| Headphones & Battery | Show connected headphones and low-battery notices. Turning this off clears queued device notices and dismisses the current device indicator. |
| Timers | Show timers and focus sessions. Existing countdowns continue while hidden, with alerts and completion sounds suppressed. |
| Shelf | Enable the Shelf and configure Clipboard History. Turning the Shelf off closes it, blocks drops, and pauses clipboard monitoring while preserving the history preference. |
| Mirror | Enable the camera preview tool. Turning it off closes an open mirror. |
| Coding Agents | Enable job updates, approval requests, and completion alerts. Turning this off stops the listener, releases pending replies, and clears displayed jobs. |
| Do Not Disturb | Turn quiet mode on or off, choose a duration, and allow meeting alerts. |
| General | Show or hide the island, toggle the idle indent, configure launch at login, reveal the app in Finder, or quit. |

## Quick Ask

### Using the question box

- Open the full dashboard and type up to 500 characters. Press **Return** or click the send arrow. The sparkles open **Settings → Quick Ask**. Mirror mode hides the box.
- The focused field supports **⌘A**, **⌘C**, **⌘X** and **⌘V** for selecting, copying, cutting and pasting plain text. **×** cancels or clears the request. **Escape** clears the field and releases keyboard focus. Closing the dashboard clears the question and reply.
- Each request includes the current question, local date, time and time zone, and a request for one to three short sentences in the user’s language. Earlier questions are excluded. Longer answers remain selectable and scrollable.
- Quick Ask renders Markdown bold, italics and inline code. KaTeX 0.19.4 renders inline and display LaTeX locally as MathML.
- Inline URLs and Markdown references display as clickable domain names. Links retain their full destinations. Sources already linked in the answer are omitted from the appended references.

### Connections and live information

| Provider | Connection |
| --- | --- |
| ChatGPT | Use **Continue with ChatGPT** in a browser, authorize plan access and select an available model. The app refreshes expiring sessions and supports sign-out. |
| OpenRouter | Sign in through a browser or enter a key under **Advanced**. |
| OpenAI API, Claude and Gemini | Save a provider API key. API billing can be separate from a chat subscription. |
| Ollama | Use an installed local model on port 11434 without an API key. |

- Each provider remembers its own model. Browser sign-in uses a temporary callback on the Mac. Keep the settings page open until it finishes.
- ChatGPT and OpenAI API requests offer native web search on every question with `tool_choice` set to `auto`. The selected model decides when to search. Availability depends on the model and plan.
- Quick Ask no longer uses keyword routing, local date answers, ESPN lookups, a manual search button or the Exa fallback. The separate live sports feed continues to power the scoreboard.
- The response parser retains streamed text and citations when the final completion contains no message. It avoids duplicating text from multiple events, accepts answers without citations and reports incomplete responses, connection failures and provider errors.

## Account privacy and local signing

- Provider credentials stay in macOS Keychain with synchronization disabled. Clipboard History skips capture while Quick Ask settings are visible.
- Each checkout has a separate ChatGPT Keychain entry and browser registration. The ignored `.build/installation-id` contains a random identifier. A fresh clone requires its own sign-in. Keep this file when cleaning build products.
- This Mac now has a local signing identity. The ignored `.build/signing-identity` contains its public certificate fingerprint. The private signing key stays in the login Keychain. No system trust settings were changed.
- `build.sh` signs the app and helper with the configured identity, verifies the app signature and stops if the configured identity is unavailable. A fresh checkout without the fingerprint file uses ad hoc signing.
- After the signing change, macOS may ask once more for access to an existing Quick Ask item. **Always Allow** lets Keychain remember access for that item and signed app. A locked Keychain, a new item or a changed signing identity can prompt again.

## Documentation and verification

### December 28

- Updated `README.md` with dashboard behavior, Quick Ask setup, privacy and signing instructions. Rebuilt, verified and restarted the local app. Quit the existing instance before opening a rebuilt copy so macOS loads the new executable.
- The latest results below come from separate runs. The final scrubber change was checked with IslandTests. The render suite also produced 127 previews.

| Suite | Passed | Highlights |
| --- | ---: | --- |
| IslandTests | 265 | Header and Sports button clicks, saved dashboard preferences, Spotify seeking and dragging. |
| HoverTests | 58 | Idle indent preference, opening inside the camera area and staying closed one point outside either side or below it. |
| SettingsTests | 52 | Clipboard shortcuts, simulated streamed replies, bold text, fractions, powers, literal code, currency and clickable citations. |

- With simulated Spotify playback, presses 11 points above and below the timeline center changed the position. Presses 13 points above and below left it unchanged. These checks cover both edges of the 24-point hover target.
- Two separately compiled test programs signed with the new identity read the same temporary Keychain item with prompts disabled. The item was deleted afterward.

**Verification limits.** The signing test used a dummy item. Access to the existing ChatGPT credential after choosing **Always Allow** was not verified. Native live search through the user’s signed-in model was also not independently confirmed.

### December 27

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
