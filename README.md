# Match Island

A native macOS 14+ app that shows Spotify playback and followed live sports at the camera notch.

## Run locally

```sh
./build.sh
open "dist/Build.noindex/Match Island.app"
```

The build lives at `dist/Build.noindex/Match Island.app` inside this project. Open the build, or the copy installed in Applications, to bring up **Match Island Settings**. You can also open Settings from the Match Island icon in the macOS menu bar, or hover over the island and click its gear.

Enable **Launch at Login** under **General** to start Match Island without a Settings window when you sign in. Use the island’s power button to **Hide Island** or **Quit Match Island**. While hidden, **Show Island** in the menu bar brings it back. The visibility preference is saved. **General** in Settings also has a visibility switch, a Quit button, and a shortcut to reveal the app in Finder.

In **Leagues**, choose **Follow League** to get every live game from that league. Open the league name to browse its games or switch to its **Teams** list. **Follow Team** adds that team's games across ESPN-covered competitions, and clicking the team name shows its upcoming fixtures. You can also follow whole sports. Use **Follow Game** on a league or team fixture to track just that matchup. In **Settings → Games**, **Schedule** shows live scores, upcoming fixtures, and finals by date. **Following** shows the games on the island and upcoming games you followed individually. **Stop Following** skips the matchup while keeping your team, league, and sport follows. Preferences are saved on this Mac. The island prioritizes individually followed games, then followed teams. Hover to see all followed live games together below Spotify. Long game lists scroll within the island.

**Score Alerts** controls what expands the island. The default highlights soccer and hockey goals, football touchdowns or comparable scoring changes, and lead changes or ties in basketball and baseball. Choose **Every score change** or **Off** to adjust this. Score alerts reveal just the affected game card under the compact island and close after six seconds. Hover over the compact bar to open the full dashboard. While you're using the island, scores update without opening an alert. The latest scoring description stays on the live game’s card.

Sports uses ESPN's public scoreboard and team directory. The initial catalog covers 12 leagues across soccer, basketball, football, baseball, and hockey. The app refreshes tracked leagues about every 15 seconds during followed live games and once a minute otherwise. Scoring alerts match ESPN’s play-by-play to the score so the cards can show who scored and how. The level of detail depends on what ESPN provides. **Replay Arsenal Goal** is still available to test the animation anytime.

To use Spotify, play a track in the desktop app and allow the macOS Automation prompt. The compact island shows a play/pause button beside the album art. Hover for the full playback controls. Click the artwork or track name to open Spotify. If you initially deny access, enable Spotify for Match Island in System Settings → Privacy & Security → Automation and choose **Retry Spotify Access** from the Match Island menu.

To see sample playback with the replay, quit Match Island and open it with `open "dist/Build.noindex/Match Island.app" --args --preview-spotify`.
