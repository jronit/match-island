<p align="center">
  <img src="docs/images/icon.png" width="84" alt="">
</p>

<h1 align="center">Match Island</h1>

<p align="center">
  <strong>Live scores, music and your next meeting, right at the MacBook notch.</strong><br>
  For any Mac on macOS 14 or later.
</p>

https://github.com/user-attachments/assets/0cd362e4-2128-45f5-ae36-5f520490f46e

## Install

You build it on your own Mac. It takes a few minutes.

**1. Get Apple’s developer tools.** Open Terminal, run this and click **Install**. If they’re already installed, skip ahead.

```sh
xcode-select --install
```

**2. Once that finishes, download, build and open Match Island.** Paste the whole block:

```sh
cd ~ && git clone https://github.com/jronit/match-island.git && cd match-island && ./build.sh &&
ditto "dist/Build.noindex/Match Island.app" "/Applications/Match Island.app" &&
open "/Applications/Match Island.app"
```

**3. Hover over the notch.** If your Mac doesn’t have one, hover at the top center of the screen.

## Set up

Click the gear in the dashboard to open settings. If you don’t see it, click the down arrow in the top-left corner first. macOS asks before the app uses your calendar, camera or Spotify.

| To get | Do this |
| --- | --- |
| Live scores | Pick your teams in **Games → Following** |
| Music | Play a song in the Spotify app |
| Meetings | Choose **Meetings → Connect Calendar** |
| Open at startup | Turn on **General → Launch at Login** |

No game on right now? Try **Games → Score Alerts → Replay Arsenal Goal**.

## What it does

<p align="center">
  <img src="docs/images/goal.jpg" width="510" alt="A goal alert at the notch: Liverpool 1–2 Manchester United, scored by Harry Maguire">
</p>

- **Scores:** live games, goal alerts, lineups and stats for the NBA, NFL, MLB, NHL, WNBA, MLS and top European soccer.
- **Spotify:** see what’s playing, pause, skip and seek.
- **Meetings:** a countdown before each call, with a button to join.
- **Quick Ask:** ask ChatGPT, Claude, Gemini or a local model a question.
- **Shelf:** hold files and links while you move them between apps.
- **Coding agents:** see when Claude Code or Codex finishes or needs you.
- **Also:** timers, clipboard history, a camera mirror, volume, brightness and battery levels.

The [guide](docs/guide.md) covers each one in detail.

## Update

```sh
cd ~/match-island && git pull && ./build.sh && {
  pkill -x MatchIsland; sleep 2
  rm -rf "/Applications/Match Island.app"
  ditto "dist/Build.noindex/Match Island.app" "/Applications/Match Island.app"
  open "/Applications/Match Island.app"
}
```

## Uninstall

Click the power button beside the gear and choose **Quit**. Then delete **Match Island** from Applications and the `match-island` folder from your home folder.

## For developers

- [Guide: Development](docs/guide.md#development) covers tests, sample data and signing.
- [Integrations](docs/integrations.md) explains how to send your own tool’s progress to the notch.
