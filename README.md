# Match Island

A native macOS 14+ app that shows Spotify playback and followed live sports at the camera notch.

## Run locally

```sh
./build.sh
open "dist/Build.noindex/Match Island.app"
```

The build lives at `dist/Build.noindex/Match Island.app` inside this project. Open the build, or the copy installed in Applications, to bring up **Match Island Settings**. You can also open Settings from the Match Island icon in the macOS menu bar, or hover over the island and click its gear.

Enable **Launch at Login** under **General** to start Match Island without a Settings window when you sign in. Use the island’s power button to **Hide Island** or **Quit Match Island**. While hidden, **Show Island** in the menu bar brings it back. The visibility preference is saved. **General** in Settings also has a visibility switch, a Quit button, and a shortcut to reveal the app in Finder.

**Settings → Following** lists your live games, teams, and leagues, followed by everything you can browse. Search finds any team, league, or sport. Follow a league to get every live game from it, or follow a whole sport. Open a league to browse its games or switch to its **Teams** list. Following a team adds its games across ESPN-covered competitions, and clicking the team name shows its upcoming fixtures. Choose **Follow** on a single game to track just that matchup. **Settings → Games** shows live scores, upcoming fixtures, and finals by date, grouped by league. **Unfollow** on a game skips that matchup while keeping your team, league, and sport follows. Preferences are saved on this Mac. The island prioritizes individually followed games, then followed teams. Hover to see all followed live games together below Spotify. Long game lists scroll within the island.

Click a game in the open island, a score alert, or any game in **Settings** to open its page. It shows the score by period, who scored, and team stats, updating about every 20 seconds while the game is on. Soccer adds goals, cards, and both lineups in formation. The other sports add a box score for each player. Before a game, it shows each team’s last five results, the venue, and where to watch. Sections appear once ESPN has the details; lineups usually arrive shortly before kickoff.

The small island shows Spotify on the left of the camera and your main game on the right, with room for one more thing, such as a timer or Claude, beside the game. When you follow several live games, point at one in the open island and click the ☆ to its left to choose it. The first star takes the main spot. A second star sits beside Spotify. When Spotify is closed, a second game shows on the left even without a star. Stars clear when the game ends.

Click a timer in the small island to pause it. While it’s paused, click it again to resume, or click the × beside it to end it.

Click the pin in the top-right corner of the open island to keep it open when the pointer leaves. Click it again to let it close.

Point at a game, meeting, agent, or command in the open island and click the × beside it to stop showing it. For a game, this unfollows just that matchup. Commands and agents keep running. **Show hidden** in the bottom row brings back anything that’s still going. An alert’s × only closes the alert.

**Score Alerts** controls what expands the island. The default picks the moments that matter in each sport:

- **Soccer:** goals, red cards, halftime, and full time.
- **Basketball:** the end of each quarter, including the final. In the last two minutes of the fourth quarter or overtime, also a game within five points, then each lead change or tie.
- **Football:** touchdowns, and the same close finishes for a game within eight points, including overtime and its final score.
- **Baseball:** lead changes and ties from the seventh inning on, and the final score.
- **Hockey:** goals.

Choose **Every score change** or **Off** to adjust this. Score alerts show just the affected game and close after six seconds. Hover over the compact bar to open the full dashboard. While you're using the island, scores update without opening an alert. The latest scoring description stays on the live game’s card.

Ten minutes before a team or game you follow starts, the island shows the start time and where to watch. For soccer, it also tells you when both lineups are out, and clicking that opens them. Following a whole league doesn’t add these alerts. Turn them off with **Score Alerts → Before a game starts**. While nothing is live, the open island shows your next game in the coming week.

Each league’s page in **Following** has a **Standings** tab, with your teams highlighted. Click a team to see its fixtures.

The island opens by itself for a meeting one minute before it starts and again at the start, a coding agent that needs you, a finished timer, a finished agent or command, a score alert, or a game about to start. It shows one at a time in that order; anything that has to wait appears next if it's still current. Keep the pointer on an alert to hold it open. When you open the dashboard, Spotify stays at the top if it’s running, the most urgent item comes next, and everything else keeps its usual order. An upcoming meeting also stays above Mirror. Meeting alerts show the meeting's title, including while you share your screen.

Sports uses ESPN's public scoreboard and team directory. The initial catalog covers 12 leagues across soccer, basketball, football, baseball, and hockey. The app refreshes tracked leagues about every 15 seconds during followed live games and once a minute otherwise. Scoring alerts match ESPN’s play-by-play to the score so the cards can show who scored and how. The level of detail depends on what ESPN provides. **Replay Arsenal Goal** is still available to test the animation anytime.

To use Spotify, play a track in the desktop app and allow the macOS Automation prompt. The compact island shows the album cover, small bars that move while music plays, and a play/pause button. The bars, progress, and the soft light behind the open player take their color from the cover. Hover for the full playback controls. Click the artwork or track name to open Spotify. If you initially deny access, enable Spotify for Match Island in System Settings → Privacy & Security → Automation and choose **Retry Spotify Access** from the Match Island menu.

## Run the tests

```bash
Tests/run.sh
```

This builds the app, runs every check, and saves pictures of the island's states to `.build/tests/pictures`. Add names such as `IslandTests` to run only those. Tests use made-up events, a throwaway place for settings, and an invisible copy of the island, though they do use the real mouse and clock, so a suite that fails gets a second try on its own. The sports checks need saved ESPN responses in `Tests/Fixtures`. Those aren't in the repository, and without them the rest still runs.

## Meetings

Click the calendar in the open island, or go to **Settings → Meetings**, and choose **Connect Calendar**. It reads the calendars on your Mac. For Google or Outlook, choose **Add Account…** on that page, sign in, and turn on Calendars for the account. Its calendars then appear in the list, where you can turn each one on or off.

The **Join** button finds the meeting link wherever it’s written in the event and names the service: Zoom, Google Meet, Teams, Webex, FaceTime, Slack, Discord, GoTo, RingCentral, Whereby, Chime, or Jitsi. Any other link in the event’s URL or location gets **Open Link**.

The calendar has one place in the open island, right below Spotify unless something more urgent goes first. It shows your next event today, or a meeting that’s about to start. Click the calendar button to expand it into the day, and again to close it. The strip across the top shows the whole day as blocks, with a marker for now, and the list below shows what’s left, including free time of 30 minutes or more. Switch to **Tomorrow** to look ahead, or click **Open Calendar** for the Calendar app. To use Google Calendar in your browser instead, change **Open Events In** in **Settings → Meetings**; events from iCloud or Exchange still open in the Calendar app.

Changes made in the Calendar app appear right away. For events added online, the island asks your Mac to check its accounts every minute and whenever you open the island, but macOS decides when to fetch them.

Click any event to unfold its details right below it, and again to fold them: who’s invited and their replies, the notes without the dial-in instructions, and buttons for linked documents. From there you can copy the join link, get directions to an address, or choose **Open in Calendar**. macOS doesn’t let apps answer invitations, so do that in Calendar. Five minutes before a meeting, a countdown appears beside the camera. The island opens one minute before, and again at the start if you haven’t joined. Meetings that overlap each get their own row. Once you join, the small bar shows how much time is left, and the island opens five minutes before the end to say what’s next. A meeting without a link counts as joined when it starts. If you don’t join one that has a link, it stays for up to 15 minutes. The island only knows you’ve joined if you use its **Join** button.

**Join** looks for the meeting’s link in the event’s URL, location, and notes, including links rewritten by Outlook and other mail filters. Zoom and Teams links open in their apps when installed, and everything else opens in your browser. **Open Link** means the event only has some other web link.

In **Settings → Meetings**, choose which calendars count and when the countdown starts. Events with no link or guests, such as appointments, appear in today’s schedule but only count down if you turn on **Count Down to Every Event**. All-day, canceled, and declined events are left out.

## Volume, brightness, headphones, and battery

The volume, mute, and brightness keys show a small level beside the camera instead of the macOS pop-up. It takes the place of the score for a moment, or sits in the top row while the island is open. Click **Allow Access…** beside **Settings → General → Volume and Brightness** and turn on Match Island under Accessibility. The app uses that access only to handle these keys; it never sees typing. Hold Shift and Option for smaller steps.

The keys work the usual macOS way while the island is hidden, and for speakers or displays the app can’t adjust. Brightness relies on a private macOS framework, so an update could break it. If that framework is missing, those keys go back to macOS. `build.sh` signs the app so macOS recognizes it by its identifier, which keeps permissions after a rebuild. Another program on your Mac could claim that identifier and get the same access, so sign with a real certificate before sharing the app.

Volume changes made on headphones, or anywhere else on the Mac, show the same way.

When wireless headphones connect, the bar shows them beside the camera for a few seconds, with their battery if macOS reports it. For earbuds, that’s the lower of the two. It does the same for this Mac’s battery at 20% and 10%. These wait until any alert or the open island closes.

The open island keeps every battery on one line of small rings: headphones while they’re connected, their case when macOS reports it, and this Mac or a Bluetooth mouse, keyboard, or trackpad from 20% down. Left and right earbuds share a ring unless they’re at least 10% apart. Rings are white, and red at 20% or below. With more than four, the lowest four show. Rest the pointer on one for its name, or click the × at the end of the line to hide them until they reconnect or charge. Turn all of this off with **Headphones and Battery** in **General**.

## Shelf

Rest the pointer on the tray icon to peek at the Shelf. It closes when you move off it, unless you click something in it. Click the icon to keep the Shelf open, and again to close it. Drag files, links, or text to the island to keep them there, then drag them out wherever you need them. Click to select, Command-click to add or remove one, and Shift-click for a range. Drag sideways to select across, or drag down to take files out. Dragging a selected file takes the whole selection.

Double-click an item to open it. Right-click for **Open**, **Show in Finder**, **Copy**, and **Remove from Shelf**.

Use **Paste** to add text, links, files, or images from the clipboard. While the Shelf is open and the pointer is on the island, ⌘V pastes and ⌘C copies the selection. Hover over an item for a button that copies it, or the whole selection if it’s selected. Text drags out and copies as text.

**Clipboard**, beside **Shelf**, shows your last 10 copies from any app, newest first. **Keep** puts one on the Shelf. It skips copies that apps mark as private, such as passwords, and copies made on another device. Copies are forgotten when you quit. Turn it off with **Clipboard History** in **General** settings.

**Shrink**, **Convert**, and **Zip** work on the selection, or on everything that applies when nothing is selected. Each adds new files to the Shelf, selected and ready to drag out, and never changes the originals.

- **Shrink** fits an image within 2048 pixels and compresses it. Images without transparency become JPEG, except HEIC, which stays HEIC.
- **Convert** makes a full-size JPEG, PNG, or HEIC copy. New images don't keep details such as the photo's location.
- **Zip** puts files and folders into one archive.

The Shelf is saved on this Mac and comes back when you reopen the app, including pasted text. New files, such as pasted images, are kept in `~/Library/Caches/Match Island`. Once they’re off the Shelf, they’re removed at the first launch after two days.

## Coding agents and commands

The app includes a small `island` command. Link it somewhere on your `PATH`:

```sh
ln -sf "$PWD/dist/Build.noindex/Match Island.app/Contents/MacOS/island" ~/.local/bin/island
```

```sh
island "Deploy finished"            # show a message
island run ./build.sh               # show it while it runs, then alert with the result
island run --title "Tests" npm test # the same, with a name; the exit code is passed on
island progress 40 "Uploading"      # show progress; 100 finishes it
```

`island hooks claude` prints the hooks to merge into `~/.claude/settings.json`, and `island hooks codex` prints those for `~/.codex/hooks.json` (Codex asks you to trust new hooks). They expect `island` at `~/.local/bin/island` and do nothing if it's missing or the app is closed. The island then shows each session while it works, opens when one asks for permission or has a question, and shows a one-line summary when it finishes. Clicking it brings its app forward and, in Terminal, selects the right tab after you allow Automation access.

Agents and `island run` don't open the island while their app is in front. Finished items clear after you've seen them in the dashboard, or a few seconds after you return to their app. The dashboard shows up to four jobs. Claude Code doesn't report when you approve a command, so “Needs you” can stay for a couple of seconds after you do. Messages travel over a private socket on this Mac and aren't saved.

To see sample playback with the replay, quit Match Island and open it with `open "dist/Build.noindex/Match Island.app" --args --preview-spotify`.
