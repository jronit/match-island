import ServiceManagement
import SwiftUI

struct IslandSettings: View {
    @ObservedObject var sports: LiveSports
    @ObservedObject var calendar: MeetingCalendar
    @ObservedObject var quiet: DoNotDisturb
    @ObservedObject var clipboard: ClipboardHistory
    @ObservedObject var keys: SystemKeys
    @ObservedObject var glances: SystemGlances
    @ObservedObject var presentation: IslandPresentation
    let setVisibility: (Bool) -> Void
    let quit: () -> Void
    @StateObject private var directory = TeamLists()

    enum GamesPage: String, CaseIterable {
        case board = "Games", following = "Following", alerts = "Score Alerts"
    }

    enum Section: String, CaseIterable, Identifiable {
        case ask = "Quick Ask", games = "Games", music = "Music", meetings = "Meetings"
        case levels = "Volume & Brightness", devices = "Headphones & Battery"
        case timers = "Timers", shelf = "Shelf", mirror = "Mirror", jobs = "Coding Agents"
        case quiet = "Do Not Disturb", general = "General"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .ask: "sparkles"
            case .games: "sportscourt"
            case .music: "music.note"
            case .meetings: "calendar"
            case .levels: "speaker.wave.2"
            case .devices: "headphones"
            case .timers: "timer"
            case .shelf: "tray"
            case .mirror: "camera"
            case .jobs: "terminal"
            case .quiet: "moon"
            case .general: "gearshape"
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<Section?>(
                get: { presentation.settingsSection },
                set: { if let section = $0 { presentation.settingsSection = section } }
            )) {
                SwiftUI.Section { ForEach([Section.games, .music, .meetings, .ask], content: sidebarRow) }
                SwiftUI.Section { ForEach([Section.levels, .devices], content: sidebarRow) }
                SwiftUI.Section { ForEach([Section.timers, .shelf, .mirror, .jobs, .quiet], content: sidebarRow) }
                SwiftUI.Section { sidebarRow(.general) }
            }
            .navigationSplitViewColumnWidth(min: 208, ideal: 220, max: 260)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            detail
                .toggleStyle(.switch)
        }
        .toolbar {
            // Pages without toolbar controls keep the same toolbar height, so the sidebar never shifts.
            ToolbarItem(placement: .primaryAction) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
        }
        .frame(minWidth: 690, minHeight: 455)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder private var detail: some View {
        let section = presentation.settingsSection
        switch section {
        case .ask: QuickAskSettings(ask: presentation.ask)
        case .games:
            VStack(spacing: 0) {
                HStack {
                    Toggle("Show Games", isOn: presentation.binding(for: .games))
                    Spacer()
                    if presentation.enabled(.games) {
                        Picker("Single Game Score", selection: $presentation.splitsSingleGame) {
                            Text("Split").tag(true)
                            Text("Together").tag(false)
                        }
                        .pickerStyle(.segmented)
                        .fixedSize()
                        .help("With one live game, put a team on each side of the camera, or keep the score together on the left.")
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
                if presentation.enabled(.games) {
                    Picker("Games", selection: $presentation.gamesPage) {
                        ForEach(GamesPage.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented)
                    .padding(.horizontal, 20).padding(.bottom, 12)
                    Divider()
                    switch presentation.gamesPage {
                    case .board: GamesBoard(sports: sports, path: $presentation.gamesPath)
                    case .following: FollowingPage(sports: sports, directory: directory, path: $presentation.followingPath)
                    case .alerts: ScoreAlertsPage(sports: sports)
                    }
                } else {
                    Text("Your followed teams, leagues, and alert settings are saved.")
                        .foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .navigationTitle("Games")
        case .general:
            GeneralPage(presentation: presentation, setVisibility: setVisibility, quit: quit)
        case .meetings: MeetingsPage(calendar: calendar, quiet: quiet)
        default:
            Form {
                featureSettings(section)
            }
            .formStyle(.grouped)
            .navigationTitle(section.rawValue)
        }
    }

    @ViewBuilder private func featureSettings(_ section: Section) -> some View {
        switch section {
        case .music:
            SwiftUI.Section {
                Toggle("Show Spotify", isOn: presentation.binding(for: .music))
                Picker("Hide Paused Spotify", selection: $presentation.pauseMinutes) {
                    Text("Never").tag(Spotify.neverHides)
                    Text("Immediately").tag(0)
                    ForEach([1, 2, 5, 10, 15, 30, 60], id: \.self) { minutes in
                        Text(minutes == 1 ? "After 1 minute" : "After \(minutes) minutes").tag(minutes)
                    }
                }
                .disabled(!presentation.enabled(.music))
            } footer: {
                Text("When Spotify is hidden, scores can use both sides of the notch.")
            }
        case .levels:
            SwiftUI.Section {
                Toggle("Show Volume & Brightness", isOn: Binding(get: { keys.enabled }, set: keys.setEnabled))
                if keys.enabled && !keys.allowed {
                    LabeledContent("Accessibility access required") {
                        Button("Allow Access…", action: keys.requestAccess)
                    }
                }
            } footer: {
                Text("Display volume and brightness changes in the island instead of the macOS pop-up.")
            }
        case .devices:
            Toggle(isOn: Binding(get: { glances.showsDevices }, set: glances.setShowsDevices)) {
                Text("Show Headphones & Battery")
                Text("Show connected wireless headphones and warn when this Mac, a mouse, or a keyboard reaches 20% battery.")
            }
        case .shelf:
            Toggle("Show Shelf", isOn: presentation.binding(for: .shelf))
            Toggle(isOn: Binding(get: { clipboard.enabled }, set: clipboard.setEnabled)) {
                Text("Clipboard History")
                Text("Keep your last \(ClipboardHistory.limit) copies in the Shelf until you quit. Skips anything marked private, such as passwords.")
            }
            .disabled(!presentation.enabled(.shelf))
        case .timers:
            Toggle(isOn: presentation.binding(for: .timers)) {
                Text("Show Timers")
                Text("Start timers and focus sessions from the island. Existing timers keep counting while hidden, without alerts.")
            }
        case .mirror:
            Toggle(isOn: presentation.binding(for: .mirror)) {
                Text("Show Mirror")
                Text("Use the camera for a quick preview. The camera turns on only when you open the mirror.")
            }
        case .jobs:
            Toggle(isOn: presentation.binding(for: .jobs)) {
                Text("Show Coding Agents")
                Text("Show jobs, approval requests, and completed commands from connected coding tools.")
            }
        case .quiet:
            Toggle("Do Not Disturb", isOn: Binding(get: { quiet.isOn }, set: {
                if $0 { quiet.turnOn(.open) } else { quiet.turnOff() }
            }))
            if quiet.isOn {
                LabeledContent("Duration") {
                    Menu(quiet.summary) {
                        ForEach(DoNotDisturb.Length.allCases, id: \.self) { length in
                            Button(length.title) { quiet.turnOn(length) }
                        }
                    }
                }
            }
            Toggle("Allow Meeting Alerts", isOn: Binding(get: { quiet.allowsMeetings }, set: quiet.setAllowsMeetings))
        case .games, .general, .meetings, .ask: EmptyView()
        }
    }

    private func sidebarRow(_ section: Section) -> some View {
        Label {
            Text(section.rawValue)
        } icon: {
            Image(systemName: section.icon).foregroundStyle(.secondary)
        }
        .tag(section)
    }
}

private struct GeneralPage: View {
    @ObservedObject var presentation: IslandPresentation
    let setVisibility: (Bool) -> Void
    let quit: () -> Void
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { presentation.isVisible }, set: setVisibility)) {
                    Text("Show Island")
                    Text(presentation.isVisible
                         ? "Show activities at the camera notch."
                         : "Open Match Island from Spotlight or the menu bar to show it again.")
                }
                Toggle(isOn: $presentation.showIdleIndent) {
                    Text("Show Idle Indent")
                    Text("Turn off to hide the idle indicator and open the dashboard only when the pointer enters the notch.")
                }
                Toggle(isOn: Binding(
                    get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                    set: setLaunchAtLogin
                )) {
                    Text("Launch at Login")
                    Text("Start quietly in the menu bar when you sign in.")
                }
                if loginStatus == .requiresApproval {
                    LabeledContent {
                        Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                    } label: {
                        Text("Allow Match Island in Login Items to finish enabling it.")
                            .foregroundStyle(.secondary)
                    }
                }
                if let loginError { Text(loginError).foregroundStyle(.red) }
            }
            Section {
                HStack {
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    .help("Reveal Match Island in Finder")
                    Spacer()
                    Button("Quit Match Island", action: quit)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
        .onAppear { loginStatus = SMAppService.mainApp.status }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        loginError = nil
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            loginError = error.localizedDescription
        }
        loginStatus = service.status
    }
}

private struct MeetingsPage: View {
    @ObservedObject var calendar: MeetingCalendar
    @ObservedObject var quiet: DoNotDisturb

    private var accounts: [(name: String, calendars: [MeetingCalendar.Source])] {
        Dictionary(grouping: calendar.sources, by: \.account).map { ($0.key, $0.value) }.sorted { $0.name < $1.name }
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { calendar.enabled }, set: calendar.setEnabled)) { label }
                if calendar.enabled && !calendar.hasAccess {
                    LabeledContent {
                        Button(calendar.needsSystemSettings ? "Calendar Access…" : "Connect Calendar",
                               action: calendar.connect)
                            .disabled(calendar.requestingAccess)
                    } label: { Text("Calendar access required") }
                }
            }
            if calendar.hasAccess, calendar.enabled {
                Section {
                    Picker(selection: Binding(get: { calendar.leadMinutes }, set: calendar.setLeadMinutes)) {
                        ForEach(MeetingCalendar.leadChoices, id: \.self) { Text("\($0) minutes before").tag($0) }
                    } label: {
                        Text("Start Countdown")
                        Text("The island also opens one minute before, and again at the start if you haven’t joined.")
                    }
                    .pickerStyle(.menu)
                    Toggle(isOn: Binding(get: { calendar.includesSolo }, set: calendar.setIncludesSolo)) {
                        Text("Count Down to Every Event")
                        Text("Include events with no link or guests, such as appointments. They’re always in today’s schedule.")
                    }
                    Toggle(isOn: Binding(get: { quiet.allowsMeetings }, set: quiet.setAllowsMeetings)) {
                        Text("Open During Do Not Disturb")
                        Text("Turn on Do Not Disturb with the moon in the open island. Timers always come through.")
                    }
                    Picker(selection: Binding(get: { calendar.opensGoogle }, set: calendar.setOpensGoogle)) {
                        Text("Calendar App").tag(false)
                        Text("Google Calendar").tag(true)
                    } label: {
                        Text("Open Events In")
                        Text("Google Calendar opens in your browser, on the event’s day.")
                    }
                    .pickerStyle(.menu)
                }
                Section {
                    LabeledContent {
                        Button("Add Account…", action: calendar.addAccount)
                    } label: {
                        Text("Google, Outlook, and Others")
                        Text("Add the account to your Mac and turn on Calendars for it. Its calendars then appear below.")
                    }
                }
                ForEach(accounts, id: \.name) { account in
                    Section(account.name.isEmpty ? "Calendars" : account.name) {
                        ForEach(account.calendars) { source in
                            Toggle(source.title, isOn: Binding(
                                get: { !calendar.skippedCalendars.contains(source.id) },
                                set: { calendar.setCalendar(source.id, shown: $0) }
                            ))
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Meetings")
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            calendar.refresh()
        }
    }

    @ViewBuilder private var label: some View {
        Text("Show Meetings")
        Text("Uses the calendars on your Mac, from any account you’ve added.")
    }
}

private struct ScoreAlertsPage: View {
    @ObservedObject var sports: LiveSports

    var body: some View {
        Form {
            Section {
                Picker("Expand the island for", selection: Binding(
                    get: { sports.preferences.alerts }, set: sports.setAlerts
                )) {
                    ForEach(ScoreAlerts.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
            } footer: {
                Text("Goals, touchdowns, red cards, close finishes, and big breaks like halftime, depending on the sport.")
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                Toggle("Before a game starts", isOn: Binding(
                    get: { sports.preferences.pregameAlerts }, set: sports.setPregameAlerts
                ))
            } footer: {
                Text("Ten minutes before, for teams and games you follow. Soccer also tells you when lineups are out.")
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                LabeledContent("See how an alert looks") {
                    Button("Replay Arsenal Goal") { sports.replayGoal() }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Score Alerts")
    }
}
