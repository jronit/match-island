"""Copies the app's sources and opens them up for one test program.

The app is a single module with private state, so each suite compiles its own copy where the parts it checks
are visible, saved settings go to a throwaway place, and anything that needs a real mouse or drag is stubbed.
A replacement that no longer matches stops with an error, so a change to the app can't quietly skip a check.
"""
import pathlib, re, shutil, sys

root = pathlib.Path(__file__).resolve().parent
suite, folder = sys.argv[1], pathlib.Path(sys.argv[2])
shutil.rmtree(folder, ignore_errors=True)
folder.mkdir(parents=True)
for source in [*(root.parent / "Sources").glob("*.swift"), root / f"{suite}.swift"]:
    shutil.copy(source, folder)

test = (root / f"{suite}.swift").read_text()


def edit(name, change):
    path = folder / name
    path.write_text(change(path.read_text()))


def swap(name, old, new, count=1):
    def change(text):
        if text.count(old) != count:
            sys.exit(f"relax.py: {name} has {text.count(old)} of {old.strip()[:60]!r}, not {count}")
        return text.replace(old, new)
    edit(name, change)


def settable(*names):
    for name in names:
        edit(f"{name}.swift", lambda text: text.replace("private(set) ", ""))


def visible(*names):
    for name in names:
        edit(f"{name}.swift", lambda text: re.sub(r"^    private ", "    ", text, flags=re.M))


edit("App.swift", lambda text: text[:text.index("\n@main") + 1])
games = suite == "GameTests"
# The suites run side by side, so each has its own settings.
place = f"matchisland.harness.{suite}"
for path in folder.glob("*.swift"):
    if path.stem != suite:
        text = path.read_text()
        text = text.replace("UserDefaults? = .standard", "UserDefaults? = nil")
        text = text.replace("UserDefaults = .standard", f'UserDefaults = UserDefaults(suiteName: "{place}")!')
        path.write_text(text.replace("UserDefaults.standard", f'UserDefaults(suiteName: "{place}")!'))

if games:
    settable("LiveSports", "UpcomingGames", "SystemKeys", "Meetings")
    visible("App", "LiveSports", "UpcomingGames", "Meetings")
    swap("FollowingPage.swift", "@State private var page: Page = .games",
         '@State private var page: Page = testPage == "table" ? .standings : .games')
    swap("SportsFeed.swift", 'let data = try await get("summary", in: game.league, query: [.init(name: "event", value: game.eventID)])',
         'let data = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1] + "/" + game.eventID + ".json"))')
    swap("GamePage.swift", "            content.frame(maxWidth",
         "            Color.clear.frame(height: 0).onChange(of: pages) { page = pages.first { "
         '$0.title.lowercased().hasPrefix(testPage!) || (testPage == "stats" && $0 == .stats) } ?? .summary }\n'
         "            content.frame(maxWidth")
else:
    settable("App", "LiveSports", "Spotify", "IslandActivities", "Meetings", "IslandShelf", "ClipboardHistory", "IslandMirror",
             "IslandJobs", "Urgency", "SystemGlances", "SystemKeys")
    visible("App", "LiveSports", "IslandActivities", "Meetings", "IslandJobs")
    swap("SystemGlances.swift", "    private func set(", "    func set(")
    swap("Meetings.swift", "    var meeting: UpcomingMeeting? {\n",
         "    var meeting: UpcomingMeeting? { get { nearest } set { meetings = newValue.map { [$0] } ?? [] } }\n"
         "    var nearest: UpcomingMeeting? {\n")

if suite == "IslandTests":
    visible("Spotify")

if suite == "ShelfTests":
    swap("IslandShelf.swift", "to pasteboard: NSPasteboard = .general", 'to pasteboard: NSPasteboard = NSPasteboard(name: .init("mi.shl"))')
    swap("ShelfTools.swift", "FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]",
         'URL(fileURLWithPath: CommandLine.arguments[1] + "-cache")')

    def stub_drag(text):
        start = text.index("            let session = beginDraggingSession")
        return text[:start] + "            stubDrags.append(dragged.count)\n" + text[text.index("        }", start):]
    edit("ShelfTracker.swift", stub_drag)

if "forceHover" in test:
    def hover(text):
        start = text.index("struct Closable")
        rest = text[start:].replace("if hovering {", "if hovering || forceHover {", 1)
        return text[:start] + rest.replace("starred || hovering", "starred || hovering || forceHover", 1)
    edit("IslandView.swift", hover)

if suite == "HoverTests":
    swap("IslandView.swift", "label: { card }\n            .buttonStyle(CardButtonStyle())",
         "label: { card }\n            .buttonStyle(CardButtonStyle()).onReceive(testHover) { gameHovered(game, $0 == game.id) }")
    edit("IslandView.swift", lambda text: text.replace("NSEvent.mouseLocation", "testMouse"))
    swap("IslandView.swift", "                gameHovered(game, hovering)\n", "                _ = hovering\n")
    edit("App.swift", lambda text: text.replace("NSEvent.pressedMouseButtons", "0"))
