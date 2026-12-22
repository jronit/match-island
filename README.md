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

**Score Alerts** controls what expands the island. The default highlights soccer and hockey goals, football touchdowns or comparable scoring changes, and lead changes or ties in basketball and baseball. Choose **Every score change** or **Off** to adjust this. Score alerts show just the affected game and close after six seconds. Hover over the compact bar to open the full dashboard. While you're using the island, scores update without opening an alert. The latest scoring description stays on the live game’s card.

The island opens by itself for a meeting one minute before it starts, a coding agent that needs you, a finished timer, a finished agent or command, or a score alert. It shows one at a time in that order; anything that has to wait appears next if it's still current. Keep the pointer on an alert to hold it open. When you open the dashboard, the most urgent item moves to the top and everything else keeps its usual order. An upcoming meeting also stays above Mirror. Meeting alerts show the meeting's title, including while you share your screen.

Sports uses ESPN's public scoreboard and team directory. The initial catalog covers 12 leagues across soccer, basketball, football, baseball, and hockey. The app refreshes tracked leagues about every 15 seconds during followed live games and once a minute otherwise. Scoring alerts match ESPN’s play-by-play to the score so the cards can show who scored and how. The level of detail depends on what ESPN provides. **Replay Arsenal Goal** is still available to test the animation anytime.

To use Spotify, play a track in the desktop app and allow the macOS Automation prompt. The compact island shows a play/pause button beside the album art. Hover for the full playback controls. Click the artwork or track name to open Spotify. If you initially deny access, enable Spotify for Match Island in System Settings → Privacy & Security → Automation and choose **Retry Spotify Access** from the Match Island menu.

## Shelf

Drag files or links to the island to keep them on the Shelf, then drag them out wherever you need them. Click to select, Command-click to add or remove one, and Shift-click for a range. Drag sideways to select across, or drag down to take files out. Dragging a selected file takes the whole selection.

**Shrink**, **Convert**, and **Zip** work on the selection, or on everything that applies when nothing is selected. Each adds new files to the Shelf, selected and ready to drag out, and never changes the originals.

- **Shrink** fits an image within 2048 pixels and compresses it. Images without transparency become JPEG, except HEIC, which stays HEIC.
- **Convert** makes a full-size JPEG, PNG, or HEIC copy. New images don't keep details such as the photo's location.
- **Zip** puts files and folders into one archive.

The Shelf empties when you quit. New files are kept in `~/Library/Caches/Match Island` and removed at the first launch after two days, so drag out anything you want to keep.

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

`island hooks claude` prints the hooks to merge into `~/.claude/settings.json`, and `island hooks codex` prints those for `~/.codex/hooks.json` (Codex asks you to trust new hooks). They expect `island` at `~/.local/bin/island` and do nothing if it's missing or the app is closed. The island then shows each session while it works, opens when one asks for permission or has a question, and shows a one-line summary when it finishes. **Open** brings its app forward and, in Terminal, selects the right tab after you allow Automation access.

Agents and `island run` don't open the island while their app is in front. Finished items clear after you've seen them in the dashboard, or a few seconds after you return to their app. The dashboard shows up to four jobs. Claude Code doesn't report when you approve a command, so “Needs you” can stay for a couple of seconds after you do. Messages travel over a private socket on this Mac and aren't saved.

To see sample playback with the replay, quit Match Island and open it with `open "dist/Build.noindex/Match Island.app" --args --preview-spotify`.
