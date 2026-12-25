# Integrating with Match Island

Match Island shows what a tool is doing at the camera notch. Any program on your Mac can send it a message, with or without the `island` command. This page describes that message format, so a tool can show a job, progress, or a question on the island.

## How messages arrive

- A message is one JSON object, sent over a local Unix socket at `~/Library/Application Support/Match Island/island.sock`. Only your user can reach the socket.
- Each connection carries one message, up to 64 KB. The app reads it and closes the connection.
- Tests can point the app and the `island` command at another socket with the `MATCH_ISLAND_SOCKET` environment variable.
- A message is kept for display only. Nothing is written to disk.

## The message

| Field | Required | Meaning |
| --- | --- | --- |
| `id` | yes | Stable name for one job. Later messages with the same `id` update it. Up to 200 characters. |
| `source` | yes | `command` for your own tools, `note` for a one-off message. The app also uses `claude` and `codex` for coding agents. |
| `event` | yes | What happened. See the table below. |
| `title` | no | Short name shown on the card. Up to 120 characters. |
| `detail` | no | One line of context. Up to 300 characters. |
| `progress` | no | A number from 0 to 1. Values outside that range are clamped. |
| `subagent` | no | Names a sub-task so its questions are tracked separately. Up to 120 characters. |
| `bundleID`, `tty`, `pid` | no | Where the job came from. Used to bring its window forward and to clear the job when its process ends. |
| `tool` | no | The name of the tool sending it. The first message from a new tool waits until you allow it. Up to 120 characters. |
| `awaitsAnswer` | no | `true` for a permission request. The connection stays open, and the app writes back `{"behavior":"allow"}` or `{"behavior":"deny"}`. |

Unknown fields are ignored, so a newer tool can send fields an older app doesn't use. A message is one line of JSON ending with a newline.

## Tools ask first

A message with a `tool` name waits until you decide. The island shows one card, "Allow <tool> to show jobs here?", with **Allow** and **Don’t allow**. Allowing it shows the waiting messages, and later messages from that tool show right away. Refusing it hides that tool's messages from then on. Hiding the card without choosing asks again next time. Messages without a `tool` are your own, and they show right away.

## Answering a permission request

A Claude Code or Codex permission request can be answered on the notch. The island's `PermissionRequest` hook waits for the answer, and returns it to the agent as the agent's own permission decision. If nobody answers in time, the hook prints nothing and Claude Code shows its usual prompt. The wait is 100 seconds by default, set with `MATCH_ISLAND_REPLY_TIMEOUT`.

The hook's timeout must be longer than that wait. `island hooks claude` prints 120 seconds for this hook. A hook configured with the old 2-second timeout is cut off before an answer can arrive, so the notch's buttons won't reach the agent until the timeout is updated.

## Events

| Event | What the island does |
| --- | --- |
| `working` | Starts the job, or restarts it with new work. Shows elapsed time, or a percentage when `progress` is set. |
| `active` | Shows that the job is making progress again after a question. |
| `needsYou` | Asks the user. Shows the card in front of the user with `detail` as the question. |
| `answered` | Clears the question for that `subagent`. |
| `done` | Finishes the job. `detail` is shown as the result. |
| `failed` | Finishes the job with a failed state. `detail` is shown as the result. |
| `ended` | Removes the job without a result. |

A finished job clears once you're in its app for a few seconds, or after 30 minutes. A job whose process has stopped is removed.

## The `island` command

```sh
island "Deploy finished"                 # a one-off note
island run --title "Tests" npm test      # runs a command and reports its result
island progress 40 "Uploading"           # progress; 100 finishes it
island hooks claude                      # prints the Claude Code hook configuration
```

`island run` passes through the command's exit code, so it works in scripts.

## Compatibility

- Fields are only added, never renamed or removed. Events keep their meaning.
- Tools should treat unknown events as no-ops, so a newer app can add events without breaking them.
- Source names are part of the protocol. A new kind of tool will need a new source name, which is a versioned change.

## Not yet decided

- **Tools are trusted by name.** A tool names itself, so the first-use card is a consent step, not a security boundary. Any program running as your user can use the socket. Locking this down further would need the app to check who is connecting.
- **Distribution.** Other people's copies of the app need a Developer ID signature and notarization before they can run it without warnings.
