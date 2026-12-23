import ServiceManagement
import SwiftUI

struct IslandSettings: View {
    @ObservedObject var sports: LiveSports
    @ObservedObject var calendar: MeetingCalendar
    let clipboard: ClipboardHistory
    let keys: SystemKeys
    let glances: SystemGlances
    @ObservedObject var presentation: IslandPresentation
    let setVisibility: (Bool) -> Void
    let quit: () -> Void
    @StateObject private var directory = TeamLists()

    enum Section: String, CaseIterable, Identifiable {
        case games = "Games", following = "Following", general = "General", alerts = "Score Alerts"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .games: "calendar"
            case .following: "star"
            case .general: "gearshape"
            case .alerts: "bell"
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<Section?>(
                get: { presentation.settingsSection },
                set: { if let section = $0 { presentation.settingsSection = section } }
            )) {
                SwiftUI.Section { ForEach([Section.games, .following], content: sidebarRow) }
                SwiftUI.Section { ForEach([Section.general, .alerts], content: sidebarRow) }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 180, max: 220)
            .toolbar(removing: .sidebarToggle)
        } detail: {
            switch presentation.settingsSection {
            case .games: GamesBoard(sports: sports, path: $presentation.gamesPath)
            case .following:
                FollowingPage(sports: sports, directory: directory, path: $presentation.followingPath)
            case .general:
                GeneralPage(calendar: calendar, clipboard: clipboard, keys: keys, glances: glances, presentation: presentation,
                            setVisibility: setVisibility, quit: quit)
            case .alerts: ScoreAlertsPage(sports: sports)
            }
        }
        .toolbar {
            // Pages without toolbar controls keep the same toolbar height, so the sidebar never shifts.
            ToolbarItem(placement: .primaryAction) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
        }
        .frame(minWidth: 690, minHeight: 455)
        .preferredColorScheme(.dark)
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
    @ObservedObject var calendar: MeetingCalendar
    @ObservedObject var clipboard: ClipboardHistory
    @ObservedObject var keys: SystemKeys
    @ObservedObject var glances: SystemGlances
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
                if calendar.hasAccess {
                    Toggle(isOn: Binding(get: { calendar.enabled }, set: calendar.setEnabled)) { meetingLabel }
                } else {
                    LabeledContent {
                        Button(calendar.needsSystemSettings ? "Calendar Access…" : "Connect Calendar",
                               action: calendar.connect)
                            .disabled(calendar.requestingAccess)
                    } label: { meetingLabel }
                }
                Toggle(isOn: Binding(get: { clipboard.enabled }, set: clipboard.setEnabled)) {
                    Text("Clipboard History")
                    Text("Keep your last \(ClipboardHistory.limit) copies in the Shelf until you quit. Skips anything marked private, such as passwords.")
                }
            }
            Section {
                if keys.allowed {
                    Toggle(isOn: Binding(get: { keys.enabled }, set: keys.setEnabled)) { keysLabel }
                } else {
                    LabeledContent {
                        Button("Allow Access…", action: keys.requestAccess)
                    } label: { keysLabel }
                }
                Toggle(isOn: Binding(get: { glances.showsDevices }, set: glances.setShowsDevices)) {
                    Text("Headphones and Battery")
                    Text("Show wireless headphones when they connect, and this Mac’s battery at 20% and 10%.")
                }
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
            calendar.refresh()
        }
    }

    @ViewBuilder private var keysLabel: some View {
        Text("Volume and Brightness")
        Text(keys.allowed ? "Show them in the island instead of the macOS pop-up."
             : "Show them in the island instead of the macOS pop-up. Needs Accessibility access to handle those keys.")
    }

    @ViewBuilder private var meetingLabel: some View {
        Text("Upcoming Meetings")
        Text("Show meetings \(MeetingCalendar.leadMinutes) minutes before they start.")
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
