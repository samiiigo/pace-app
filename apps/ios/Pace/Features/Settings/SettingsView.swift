import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(\.colorScheme) private var scheme
    @Binding var appearance: String
    @AppStorage("pacePrivateCalendarTitles") private var privateTitles = true
    @State private var exporting = false
    @State private var exportFailed = false
    @State private var exportDocument: SettingsExport?
    let plan: StudyPlan
    let manualAssignments: [InboxAssignment]
    let assignmentEdits: [InboxAssignment.ID: AssignmentEdits]
    let onActivity: () -> Void

    private var palette: TodayPalette { TodayPalette(scheme: scheme) }

    var body: some View {
        HStack {
            Text("Settings").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
            Spacer()
            Button(action: onActivity) {
                Label("Activity", systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.accent)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(palette.card, in: Capsule())
                    .overlay { Capsule().strokeBorder(palette.border) }
            }
            .buttonStyle(.plain)
        }

        SettingsGroup("Account & appearance") {
            row("Local workspace", detail: "Manual mode")
            Divider().padding(.leading, 16)
            Picker("Appearance", selection: $appearance) {
                ForEach(["System", "Light", "Dark"], id: \.self) { mode in
                    Text(mode).tag(mode)
                }
            }
            .pickerStyle(.menu)
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
        }

        SettingsGroup("Connections") {
            row("Canvas LMS", detail: "Not connected")
            Divider().padding(.leading, 16)
            row("Outlook Calendar", detail: "Not connected")
        }

        SettingsGroup("Planning & automation") {
            row("Study hours & breaks", detail: "Default: 8:00 AM–9:00 PM · 180 min daily cap")
            Divider().padding(.leading, 16)
            row("Deadline buffer", detail: "Default: 2 hours before due time")
            Divider().padding(.leading, 16)
            Toggle(isOn: $privateTitles) {
                rowLabel("Private calendar titles", detail: "Publish as “Study session”")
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
            Divider().padding(.leading, 16)
            row("Delete account & purge data", detail: "No account connected")
        }
        .fileExporter(isPresented: $exporting, document: exportDocument, contentType: .json, defaultFilename: "pace-data") { result in
            if case .failure = result { exportFailed = true }
        }
        .alert("Couldn’t export data", isPresented: $exportFailed) {
            Button("OK", role: .cancel) {}
        }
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
                assignments: plan.inboxAssignments + manualAssignments, assignmentEdits: assignmentEdits,
                sessions: plan.sessions, completedSessionIDs: plan.completed.sorted(),
                appearance: appearance, privateCalendarTitles: privateTitles
            ))
            exportDocument = SettingsExport(data: data)
            exporting = true
        } catch {
            exportFailed = true
        }
    }

    private struct LocalData: Encodable {
        let assignments: [InboxAssignment]
        let assignmentEdits: [InboxAssignment.ID: AssignmentEdits]
        let sessions: [StudyTask]
        let completedSessionIDs: [StudyTask.ID]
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
                .background(palette.card, in: RoundedRectangle(cornerRadius: 24))
        }
    }
}
