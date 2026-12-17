import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(\.colorScheme) private var scheme
    @Binding var appearance: String
    @AppStorage("pacePrivateCalendarTitles") private var privateTitles = true
    @State private var exporting = false
    @State private var exportFailed = false
    @State private var exportDocument: SettingsExport?
    @Binding var plan: StudyPlan
    let resetWorkspace: () -> Void
    let onActivity: () -> Void

    private var preferences: PlanningPreferences { plan.preferences ?? PlanningPreferences() }
    private var preferencesBinding: Binding<PlanningPreferences> {
        Binding(get: { preferences }, set: { plan.preferences = $0 })
    }

    private var palette: TodayPalette { TodayPalette(scheme: scheme) }

    var body: some View {
        HStack {
            Text("Settings").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: onActivity) {
                Label("Activity", systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
            }
            .controlSize(.large)
            .paceButton()
        }

        SettingsGroup("Account & appearance") {
            navigationRow("Profile & account", detail: plan.profile?.displayName ?? "On this device") {
                ProfileScreen(plan: $plan, reset: resetWorkspace)
            }
            Divider().padding(.leading, 16)
            LabeledContent("Appearance") {
                Picker("Appearance", selection: $appearance) {
                    ForEach(["System", "Light", "Dark"], id: \.self) { mode in
                        Text(mode).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
        }

        SettingsGroup("Connections") {
            navigationRow("Canvas & Outlook", detail: "Manage coursework and calendar sources") {
                ConnectionsScreen(plan: $plan)
            }
        }

        SettingsGroup("Planning") {
            navigationRow("Study preferences", detail: "Time zone, availability, breaks and limits") {
                Form { PlanningFields(preferences: preferencesBinding) }
                    .navigationTitle("Study preferences")
            }
        }

        SettingsGroup("Notifications") {
            navigationRow("Study reminders", detail: plan.studyReminders == true ? "On" : "Off") {
                ReminderSettings(plan: $plan)
            }
        }

        SettingsGroup("Automation") {
            row("Calendar booking", detail: "Available when calendar services are connected")
            Divider().padding(.leading, 16)
            Toggle(isOn: $privateTitles) {
                rowLabel("Private calendar titles", detail: "Use “Study session” for future calendar bookings")
            }
            .padding(16)
        }

        SettingsGroup("Learning & privacy") {
            row("Personalized pace", detail: "Unavailable in manual mode")
            Divider().padding(.leading, 16)
            Button {
                prepareExport()
            } label: {
                Label("Export local data (JSON)", systemImage: "arrow.down.to.line")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.accent)

        }
        .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .json, defaultFilename: "pace-data") { result in
            if case .failure = result { exportFailed = true }
        }
        .alert("Couldn’t export data", isPresented: $exportFailed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func navigationRow<Destination: View>(_ title: String, detail: String,
                                                   @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination()) {
            HStack {
                rowLabel(title, detail: detail)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func row(_ title: String, detail: String) -> some View {
        rowLabel(title, detail: detail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
    }

    private func rowLabel(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            Text(detail).font(.footnote).foregroundStyle(palette.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func prepareExport() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(LocalData(
                assignments: plan.inboxAssignments, recordedEffort: plan.recordedEffort,
                assignmentEdits: plan.assignmentEdits, preferences: preferences,
                sessions: plan.sessions, completedSessionIDs: plan.completed.sorted(),
                profile: plan.profile, studyReminders: plan.studyReminders ?? false, appearance: appearance, privateCalendarTitles: privateTitles
            ))
            exportDocument = SettingsExport(data: data)
            exporting = true
        } catch {
            exportFailed = true
        }
    }

    private struct LocalData: Encodable {
        let assignments: [InboxAssignment]
        let recordedEffort: [FocusEffort]
        let assignmentEdits: [InboxAssignment.ID: AssignmentEdits]
        let preferences: PlanningPreferences
        let sessions: [StudyTask]
        let completedSessionIDs: [StudyTask.ID]
        let profile: LocalProfile?
        let studyReminders: Bool
        let appearance: String
        let privateCalendarTitles: Bool
    }

    private struct SettingsExport: FileDocument {
        static let readableContentTypes: [UTType] = [.json]
        var data: Data

        init(data: Data) { self.data = data }

        init(configuration: ReadConfiguration) throws {
            guard let data = configuration.file.regularFileContents else {
                throw CocoaError(.fileReadCorruptFile)
            }
            self.data = data
        }

        func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
            FileWrapper(regularFileWithContents: data)
        }
    }
}

struct SettingsGroup<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    private let title: String
    private let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        let palette = TodayPalette(scheme: scheme)
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.secondary)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content }
                .paceCard()
        }
    }
}
