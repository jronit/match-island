<p align="center">
  <img src="docs/images/icon.png" width="84" alt="">
</p>

<h1 align="center">Match Island</h1>

<p align="center">
  <strong>Live scores, music and your next meeting, right at the MacBook notch.</strong><br>
  Hover to open the dashboard. Move away to get your screen back.
</p>

https://github.com/user-attachments/assets/0cd362e4-2128-45f5-ae36-5f520490f46e

<p align="center">
  <strong>Full demo · 1:12</strong>
  &nbsp; · &nbsp; <a href="docs/match-island.mp4?raw=true">Download 1080p MP4 · 27 MB</a>
  &nbsp; · &nbsp; <a href="#quick-start">Run on macOS 14+</a>
</p>

<p align="center">
  <a href="#the-island">The island</a> ·
  <a href="#live-sports">Live sports</a> ·
  <a href="#spotify">Spotify</a> ·
  <a href="#calendar-and-meetings">Calendar</a> ·
  <a href="#shelf-and-clipboard">Shelf</a> ·
  <a href="#timers-and-focus">Timers</a> ·
  <a href="#mac-controls">Mac controls</a> ·
  <a href="#mirror">Mirror</a> ·
  <a href="#agents-and-commands">Agents &amp; CLI</a> ·
  <a href="#development">Development</a>
</p>

## Quick start

Match Island is a native SwiftUI app for macOS 14 or later. With Xcode or the Xcode Command Line Tools installed, run these commands from the repository root.

```sh
./build.sh
open "dist/Build.noindex/Match Island.app"
```

Open **Games → Following** to pick a team, play a song in the Spotify desktop app, or choose **Meetings → Connect Calendar**. Each works independently. To see a goal without waiting for a live game, open **Games → Score Alerts** and use the replay button.

<details>
<summary><strong>Start at login, hide the island or quit</strong></summary>

**General → Show Idle Indent** is on by default. Turn it off to hide the idle indicator and open the dashboard only inside the notch. Displays without a camera cutout use a small area at the top center. Active controls and alerts remain visible.

The gear opens **General** at the bottom of the sidebar. Select a feature to switch it on or off and adjust its options. **Games** includes the schedule, **Following**, and **Score Alerts**. Turn on **Launch at Login** to start quietly. The power button lets you **Hide** or **Quit**. If you hide the island, choose **Show Island** from the Match Island menu bar icon.

<p align="center">
  <a href="docs/images/general.png"><img src="docs/images/general.png" width="590" alt="General settings for showing the island, launching at login, clipboard history, media keys and battery indicators"></a>
</p>

</details>

## The island

With one live game, the home team and score sit left of the camera and the away team’s on the right. To keep the score together on the left instead, set **Games → Single Game Score** to **Together**. With two games, one goes on each side. Spotify takes the left while it’s showing and moves scores to the right. It stays when paused, unless you choose a delay in **Music → Hide Paused Spotify**. Hover near the top center of the screen to open the dashboard. Games appear two per row. With an odd number, the main game gets a whole row, with team names and the full scoring play.

<p align="center">
  <a href="docs/images/dashboard.jpg"><img src="docs/images/dashboard.jpg" width="554" alt="Expanded dashboard with Spotify, a Zoom meeting, Liverpool versus Manchester United and Thunder versus Pistons"></a>
</p>

Hover to see everything on the bar: music, live games, meetings about to start or under way, timers and jobs. Click the down arrow in the upper-left corner for upcoming events, device batteries, tools and Quick Ask. Click the up arrow in the same corner to return to active items. Match Island remembers this choice when the notch closes and when the app restarts. When nothing is active, the full dashboard opens automatically and the arrow stays hidden until activity resumes.

**Pin** the dashboard to keep it open when the pointer leaves. Hover over a row and click **×** to hide it. Open **Show hidden** and choose **Restore** to bring it back.

<p align="center">
  <a href="docs/images/organize.jpg"><img src="docs/images/organize.jpg" width="850" alt="A pinned dashboard with close buttons, then the hidden list with a Restore button for a running job"></a>
</p>

Click the **moon** beside the pin for **Do Not Disturb**, then choose an hour, until morning, or until you turn it off. Nothing opens by itself except timers and meetings, and a small moon in the bar shows it’s on. When it ends, you see only what still matters. To hold meetings back too, turn off **Settings → Meetings → Open During Do Not Disturb**.

Hiding a game skips that matchup only. Hiding a command leaves it running. Closing an alert dismisses just that alert.

<details>
<summary><strong>What happens when several alerts arrive together?</strong></summary>

The island shows one alert at a time. In order of priority, it shows a meeting starting, an agent waiting for you, a meeting ending, a finished timer, a completed job, a score change, then a pregame reminder. A queued alert appears only if it still matters.

Hover over an alert to hold it open. Click anywhere outside it, or **×**, to close it early. In the dashboard, Spotify stays at the top and the most urgent activity moves up beneath it.

</details>

## Quick Ask

Expand the island, click the down arrow and click the sparkles beside the question box, or open **Settings → Quick Ask**. Choose a provider and enter its model ID. The app remembers a separate model for each provider.

- **ChatGPT** — Click **Continue with ChatGPT**, authorize Match Island in your browser, and return to Quick Ask to pick a model. [OpenAI’s sign-in flow](https://developers.openai.com/siwc/token-sharing-open-source/sign-in) requires an eligible account and permission to use your ChatGPT plan. Usage counts toward your plan or credits. Use **Sign Out** to disconnect.
- **OpenRouter** — Click **Sign in with OpenRouter** and approve the connection in your browser. Enter a model ID such as `openai/gpt-4.1-mini`. OpenRouter credits are separate from your chat subscription. Manual keys are under **Advanced**.
- **OpenAI API, Claude, or Gemini** — For direct API access, enter the provider’s key and click **Save Key**. API usage can incur charges separately from a chat subscription. Select **ChatGPT** for ChatGPT plan access.
- **Ollama** — Run [Ollama locally](https://docs.ollama.com/api/openai-compatibility) on port 11434 and enter an installed model name. No API key is needed for the local endpoint.

Keep the Quick Ask settings page open during browser sign-in. The browser returns to a temporary callback on this Mac. Sign-in times out after five minutes.

Click the field, type up to 500 characters, and press **Return** or click the arrow. Quick Ask handles each question independently.

Each question goes directly to your selected model with a brief answer instruction and your local date, time and time zone. No prior messages are included. ChatGPT and OpenAI API requests offer native web search on every turn. The model decides whether to search. Availability and charges depend on your model and plan. Quick Ask displays the full answer and any returned source links. Provider errors appear directly. OpenRouter and Ollama receive standard chat requests. Match Island sends no questions to a separate search service.

Quick Ask displays **bold**, *italics*, inline code and clickable source domains. Equations enclosed in `\(…\)` or `$…$` appear inline. Use `\[…\]` or `$$…$$` for display equations. The bundled [KaTeX renderer](Resources/KaTeX-LICENSE.txt) formats the math locally. Unsupported expressions fall back to text.

Click **×** to cancel or clear, or press **Escape** while editing. Closing the dashboard clears the question and reply. The box stays hidden during Mirror mode. Turn off **Show Quick Ask** to remove it entirely.

Credentials are saved per provider in macOS Keychain with synchronization disabled. Each checkout uses a separate ChatGPT Keychain entry and registration. The build generates a random identifier in the ignored `.build/installation-id` file. Rebuilding keeps the same identifier. A fresh clone or removing that file requires a new sign-in. The identifier alone cannot authorize requests. Do not share your macOS account, Keychain, or local build folder.

If macOS asks whether Match Island can access its Quick Ask item, choose **Always Allow** to remember access for that item in your macOS account. A different signing identity, a new Keychain item or a locked Keychain can prompt again. To revoke a connection, remove its authorization in ChatGPT settings.

**Remove Local Key** deletes the selected provider’s local credential. Revoke the key with the provider to disable it elsewhere. Match Island skips clipboard capture while Quick Ask settings are visible. A remote provider may retain submitted questions under its own policy.

## Live sports

### Find a game and follow it

Click the **Sports** button in the left-hand tools group. In **Games**, pick a date and use the league menu to narrow the schedule. Click **Follow** for one matchup, or open **Games → Following** to search for a team, league or entire sport.

<p align="center">
  <a href="docs/images/games.png"><img src="docs/images/games.png" width="49%" alt="Games grouped by league, with a date strip, live scores and Follow buttons"></a>
  <a href="docs/images/following.png"><img src="docs/images/following.png" width="49%" alt="Following with search, followed leagues and soccer competitions"></a>
</p>

Match Island covers the Premier League, La Liga, Bundesliga, Serie A, Ligue 1, Champions League, MLS, NBA, WNBA, NFL, MLB and NHL. Following a club also picks up its games across supported competitions.

### Choose the score beside the camera

With several live games, the bar shows one game on each side when Spotify is hidden. The two games furthest through regulation appear automatically, with overtime taking priority. Your manual stars take precedence. Click **★** to remove a game from the bar or **☆** to show it. A third star replaces the oldest. Stars clear when the game ends.

<p align="center">
  <a href="docs/images/favorites.jpg"><img src="docs/images/favorites.jpg" width="520" alt="A star beside Thunder versus Pistons selects that game for the compact bar"></a>
</p>

<p align="center">
  <a href="docs/images/compact.jpg"><img src="docs/images/compact.jpg" width="850" alt="The compact bar switches from Liverpool and Manchester United to Oklahoma City and Detroit"></a>
</p>

### From a goal to the match report

Click a score alert or a game row to open the match. Here, Harry Maguire’s 84th-minute header puts Manchester United ahead at Anfield.

<p align="center">
  <a href="docs/images/goal.jpg"><img src="docs/images/goal.jpg" width="510" alt="Liverpool 1–2 Manchester United, Harry Maguire’s 84th-minute header assisted by Bruno Fernandes"></a>
</p>

**Summary** shows how the game unfolded, including assists and cards. **Team Stats** compares possession, shots, saves and more.

<p align="center">
  <a href="docs/images/match.png"><img src="docs/images/match.png" width="49%" alt="Liverpool versus Manchester United match timeline with all three goals and two bookings"></a>
  <a href="docs/images/team-stats.png"><img src="docs/images/team-stats.png" width="49%" alt="Possession, shots, corners and saves compared side by side"></a>
</p>

### See who played

In soccer, open **Lineups** to see both teams in formation, with substitutions and the bench below. For basketball, football, baseball and hockey, **Box Score** breaks down each player’s performance. Click either screenshot to see the full table or formation.

**Play by Play** lists every play, newest first, and keeps up while the game is live.

<p align="center">
  <a href="docs/images/lineups.png"><img src="docs/images/lineups.png" width="49%" alt="Liverpool’s 4-2-3-1 facing Manchester United’s 3-4-2-1 with goals and substitutions marked"></a>
  <a href="docs/images/box-score.png"><img src="docs/images/box-score.png" width="49%" alt="Thunder and Pistons starters and bench players with minutes, points, rebounds and assists"></a>
</p>

### From the game to the season

An NBA **Summary** shows the score by quarter and the leaders in points, rebounds and assists. To see where a team ranks, open its league under **Games → Following** and choose **Standings**. Your teams are highlighted. Click a team to see its fixtures.

<p align="center">
  <a href="docs/images/leaders.png"><img src="docs/images/leaders.png" width="49%" alt="Thunder and Pistons quarter scores and game leaders"></a>
  <a href="docs/images/standings.png"><img src="docs/images/standings.png" width="49%" alt="NBA Eastern Conference standings with wins, losses, percentage, games back and streaks"></a>
</p>

The app uses ESPN’s public scoreboards, team directory and game data. It checks tracked leagues about every 15 seconds during live games and about once a minute otherwise. Details appear as ESPN supplies them. The demo combines saved games from different dates with sample activities.

### Before kickoff and during the game

Follow a team or an individual game to get a reminder ten minutes before it starts, including where to watch when available. Soccer gets a separate alert when both lineups are ready. Click it to go straight to the formations.

<p align="center">
  <a href="docs/images/pregame.jpg"><img src="docs/images/pregame.jpg" width="510" alt="Thunder versus Pistons starts in ten minutes on ESPN and ABC"></a>
</p>

League-wide follows skip pregame reminders. Click the down arrow to see your next game within the coming week. Open a pregame page to check recent form, venue and broadcast details.

<details>
<summary><strong>Which plays trigger a score alert?</strong></summary>

In **Settings → Games → Score Alerts**, choose **Goals and key score changes** (default), **Every score change** or **Off**. The **Before a game starts** switch works separately.

| Sport | Default alerts |
| --- | --- |
| Soccer | Goals, red cards, halftime and full time |
| Basketball | Quarter ends, the final and close finishes within five points |
| Football | Touchdowns and close finishes within eight points |
| Baseball | Ties and lead changes from the seventh inning onward, plus the final |
| Hockey | Goals |

Close finishes cover the last two minutes of the fourth quarter or overtime, including ties and lead changes. Score alerts last six seconds. When the dashboard is already open, the score updates in place and the latest play stays on the card.

</details>

## Spotify

Play a track in **Spotify for Mac** and allow the Automation prompt. When only Spotify is showing, the cover and playback bars sit left of the camera, with play/pause and next track on the right. With other activities, play/pause stays beside the cover. Hover to see all playback controls. Click the timeline to jump to a position, or drag to preview a time and release to seek. Click the cover or track name to bring Spotify forward.

<p align="center">
  <a href="docs/images/player.jpg"><img src="docs/images/player.jpg" width="850" alt="Two tracks showing how the album cover changes the player glow and progress bar from pink to teal"></a>
</p>

The compact playback bars, progress line and glow take their color from the artwork. If the player stays empty after you declined access, allow Spotify under **System Settings → Privacy & Security → Automation → Match Island**, then choose **Retry Spotify Access** in the menu bar.

## Calendar and meetings

### See today and tomorrow

Click the calendar icon to expand the next event into your schedule. The strip shows the whole day and marks the current time. The list shows what’s left, including gaps of at least 30 minutes. Switch to **Tomorrow** to plan ahead.

<p align="center">
  <a href="docs/images/agenda.jpg"><img src="docs/images/agenda.jpg" width="850" alt="Today with a time marker and an open 90-minute gap, alongside tomorrow’s schedule"></a>
</p>

### Open an event without leaving the island

Click an event to unfold its guest list, replies, notes and links. Open the agenda document, copy the call link or get directions to an address. Click the event again to fold it away.

<p align="center">
  <a href="docs/images/event.jpg"><img src="docs/images/event.jpg" width="530" alt="Design review expanded in place with guest replies, agenda, Figma and document links, and Join Zoom"></a>
</p>

### Join the call and see what comes next

By default, the countdown starts five minutes before the meeting. The island opens one minute before and again at the start if you haven’t joined. Overlapping meetings get separate rows.

<p align="center">
  <a href="docs/images/meeting-alert.jpg"><img src="docs/images/meeting-alert.jpg" width="49%" alt="Design review starting in 55 seconds with a Join Zoom button"></a>
  <a href="docs/images/ending.jpg"><img src="docs/images/ending.jpg" width="49%" alt="Five minutes left in Design review with Roadmap coming up next"></a>
</p>

Use **Join** in the island to start tracking the time remaining. Joining elsewhere won’t mark the meeting as joined. A call link stays available for up to 15 minutes after the start. For meetings lasting at least 15 minutes, a five-minute warning shows what’s next.

The island checks the event URL, location and notes for call links. It recognizes Zoom, Google Meet, Teams, Webex, FaceTime, Slack huddles, Discord, GoTo, RingCentral, Whereby, Chime and Jitsi. Supported Zoom and Teams links open in their installed apps. Other web links can appear as **Open Link**.

<details>
<summary><strong>Connect Google, Outlook or iCloud and choose your calendars</strong></summary>

Open **Settings → Meetings → Connect Calendar** and grant calendar access. If an account is missing, choose **Add Account…**, sign in on your Mac and enable Calendars for that account.

<p align="center">
  <a href="docs/images/meetings.png"><img src="docs/images/meetings.png" width="590" alt="Meeting settings with countdown options, calendar app choice and individual calendar switches"></a>
</p>

- **Start Countdown** offers 2, 5, 10, 15 or 30 minutes.
- **Count Down to Every Event** includes solo appointments without guests or a call link. They already appear in the schedule. All-day, canceled and declined events stay out.
- **Open Events In** lets you open Google Calendar in your browser on the event’s day. iCloud and Exchange events still open in Calendar.
- Choose individual calendars under each account. macOS controls when online changes sync. Use your calendar app to respond to invitations.

Meeting titles can appear while you share your screen. Hide the island from the power menu before sharing if needed.

</details>

## Shelf and clipboard

### Move files between apps

Drag files, links or text onto the island. Hover over the tray for a peek, or click to keep the Shelf open. Select items, then drag down to take them out together. Double-click to open an item or right-click to reveal it in Finder.

<p align="center">
  <a href="docs/images/shelf.jpg"><img src="docs/images/shelf.jpg" width="850" alt="Four items on the Shelf, then two selected images with Shrink, Convert, Zip and Copy actions"></a>
</p>

Use **⌘-click** to add or remove items, **Shift-click** for a range, or drag sideways across the row. With nothing selected, each tool acts on all compatible items. The results appear on the Shelf ready to drag out. Originals stay unchanged.

| Tool | Result |
| --- | --- |
| **Shrink** | A compressed image that fits within 2048 × 2048 pixels |
| **Convert** | A full-size JPEG, PNG or HEIC copy without photo metadata such as location |
| **Zip** | One archive containing the chosen files and folders |

### Get back something you copied

**Clipboard** shows the last ten copies, newest first. Select one and click **Keep** to save it on the Shelf. With the pointer over the open Shelf, **⌘V** adds clipboard contents and **⌘C** copies the selection.

<p align="center">
  <a href="docs/images/clipboard.jpg"><img src="docs/images/clipboard.jpg" width="850" alt="Clipboard history with text, a link, a command and an image, then a selected copy with Keep available"></a>
</p>

Clipboard history is on by default. It clears when you quit and skips remote copies and items marked private. Apps don’t always mark sensitive text, so turn off **Shelf → Clipboard History** if you don’t want copies collected.

The Shelf survives a restart, including saved text. Generated files live in `~/Library/Caches/Match Island`. Once removed from the Shelf, they’re eligible for cleanup on the first launch after two days.

## Timers and focus

Click the timer icon for a timer of **5, 10 or 15 minutes** or a focus session of **25 or 50 minutes**. For a custom timer, click the minutes, type a value from 1 to 999 and press **Return**. **Escape** restores the previous value.

<p align="center">
  <a href="docs/images/timer.jpg"><img src="docs/images/timer.jpg" width="510" alt="Timer and focus presets with a custom minutes field and Start button"></a>
</p>

Click the countdown beside the camera to pause. Click again to resume, or use **×** while paused to end it.

<p align="center">
  <a href="docs/images/timer-controls.jpg"><img src="docs/images/timer-controls.jpg" width="850" alt="A running five-minute timer and the paused state with resume and end controls"></a>
</p>

When time runs out, choose **+5 min** or **Dismiss**.

<p align="center">
  <a href="docs/images/timer-done.jpg"><img src="docs/images/timer-done.jpg" width="480" alt="Timer complete alert with five more minutes and dismiss actions"></a>
</p>

## Mac controls

### Volume and brightness

Choose **Settings → Volume & Brightness → Allow Access…** and enable Match Island in Accessibility. Volume, mute and brightness now appear beside the camera. Hold **⇧ Shift + ⌥ Option** for smaller steps.

<p align="center">
  <a href="docs/images/levels.jpg"><img src="docs/images/levels.jpg" width="850" alt="Compact volume and display brightness indicators beside music controls"></a>
</p>

Headphone volume changes appear here too. When the island is hidden or a device can’t be adjusted, macOS handles the keys as usual.

### Headphones and batteries

Connect wireless headphones to see their charge, when available. The Mac gets a low-battery alert at 20% and 10%.

<p align="center">
  <a href="docs/images/headphones.jpg"><img src="docs/images/headphones.jpg" width="490" alt="AirPods Pro connection indicator showing 82 percent charge"></a>
</p>

Open the dashboard for up to four battery rings, lowest first. Earbuds get separate rings when they differ by at least ten percentage points. The case appears when macOS reports it. The Mac, mouse, keyboard and trackpad appear at 20% or below.

<p align="center">
  <a href="docs/images/batteries.jpg"><img src="docs/images/batteries.jpg" width="520" alt="Separate left and right AirPods battery rings, case charge and a red 18 percent Mac battery"></a>
</p>

Hover for a device name. Click **×** to hide the rings until devices reconnect or recharge, or turn off **Settings → Headphones & Battery**.

## Mirror

Click the round mirror beside the Shelf to check your camera before a call. Allow Camera access the first time. The upcoming meeting stays above the preview so you can join from the same place. Click anywhere outside the island, or **×**, to close Mirror and stop the camera.

<p align="center">
  <a href="docs/images/mirror.jpg"><img src="docs/images/mirror.jpg" width="450" alt="Mirror’s camera permission screen with an upcoming Zoom meeting above it"></a>
</p>

## Agents and commands

### Know when a coding agent needs you

Connect **Claude Code** or **Codex** to see active tasks, elapsed time, questions and completion summaries. A permission request opens the island while you’re working in another app. Click the card to return to the agent and respond there.

<p align="center">
  <a href="docs/images/agent.jpg"><img src="docs/images/agent.jpg" width="505" alt="Codex asking for permission to install project dependencies"></a>
</p>

The dashboard shows up to four jobs. In Apple Terminal, Automation access lets Match Island select the right tab. Agent and command alerts stay quiet while their app is in front.

<p align="center">
  <a href="docs/images/jobs.jpg"><img src="docs/images/jobs.jpg" width="540" alt="An active Claude task, a Codex request and a completed build together in the dashboard"></a>
</p>

### Send an alert from Terminal

The app bundles an `island` command. After building, run this from the repository root. Make sure `~/.local/bin` is on your `PATH` and Match Island is open.

```sh
mkdir -p "$HOME/.local/bin"
ln -s "$PWD/dist/Build.noindex/Match Island.app/Contents/MacOS/island" "$HOME/.local/bin/island"
```

```sh
island "Deploy finished"
island run ./build.sh
island run --title "Tests" npm test
island progress 40 "Uploading"
island progress 100 "Uploading"
```

<p align="center">
  <a href="docs/images/progress.jpg"><img src="docs/images/progress.jpg" width="49%" alt="A command reporting 40 percent upload progress"></a>
  <a href="docs/images/build.jpg"><img src="docs/images/build.jpg" width="49%" alt="A release build finished in two minutes and ten seconds"></a>
</p>

`island run` passes through the command’s exit code. Reuse the same progress name to update one job. Sending 100 finishes it. Messages travel over a local socket and aren’t saved.

<details>
<summary><strong>Install the Claude Code or Codex hooks</strong></summary>

Run the command for your agent. It prints the configuration to merge into the existing file.

| Command | Configuration file |
| --- | --- |
| `island hooks claude` | `~/.claude/settings.json` |
| `island hooks codex` | `~/.codex/hooks.json` |

Keep any existing hooks when merging. Codex asks you to trust new hooks. Both integrations look for `~/.local/bin/island` and do nothing if it’s missing or Match Island is closed.

Claude Code can take a few seconds to clear **Needs you** after approval. Finished jobs clear after you see them in the dashboard or return to their app.

</details>

## Development

<details>
<summary><strong>Preview the island with sample data</strong></summary>

Quit the running app first. This starts the island with sample playback and a meeting.

```sh
open "dist/Build.noindex/Match Island.app" --args --preview-spotify --preview-meeting
```

</details>

<details>
<summary><strong>Run tests and render screenshots</strong></summary>

```sh
Tests/run.sh
Tests/run.sh IslandTests Renders
```

The first command runs all available suites. The second runs only the island checks and screenshot renderer. Look in `.build/tests/pictures` for island states and `.build/tests/games` for sports windows.

The harness uses isolated preferences, sample events and offscreen windows. Timing and hover checks use the real clock and pointer, so a failing suite gets one retry. `GameTests` requires saved ESPN responses in `Tests/Fixtures`. The runner skips that suite when the fixtures are absent from a fresh clone.

</details>

<details>
<summary><strong>Local signing and macOS compatibility</strong></summary>

For stable local signing across rebuilds, keep the same signing certificate and private key in your Mac’s Keychain. Put the certificate’s 40-character SHA-1 fingerprint from `security find-identity -p codesigning` in `.build/signing-identity` on its own line. This ignored file contains only a certificate identifier. Never put a private key in the checkout. [build.sh](build.sh) uses the configured identity for the app and helper, verifies the app signature, and stops if the certificate is unavailable.

A checkout without this file uses ad hoc signing. Rebuilding an ad hoc app can cause macOS to ask for permission again. Keep both `.build/signing-identity` and `.build/installation-id` when cleaning build products. Local self-signed identities are for development on your own Mac. Use Developer ID signing and notarization for distribution.

Brightness control uses the private DisplayServices framework. If a macOS update removes the required functions, the keys fall back to macOS.

</details>
