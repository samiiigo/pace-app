import SwiftUI
import UserNotifications

struct LocalProfile: Codable, Equatable {
    var name = ""
    var institution = ""
}

struct WorkspaceSetup: View {
    @EnvironmentObject private var auth: PaceAuth
    let finish: (LocalProfile, PlanningPreferences) -> Void
    @State private var profile: LocalProfile
    @State private var preferences: PlanningPreferences
    @State private var step = Step.welcome

    init(profile: LocalProfile, preferences: PlanningPreferences,
         finish: @escaping (LocalProfile, PlanningPreferences) -> Void) {
        _profile = State(initialValue: profile)
        _preferences = State(initialValue: preferences)
        self.finish = finish
    }

    private enum Step: Int, CaseIterable {
        case welcome, sources, planning, review

        var title: String {
            switch self {
            case .welcome: "Welcome to Pace"
            case .sources: "Coursework and calendar"
            case .planning: "Your study routine"
            case .review: "Review your setup"
            }
        }

        var action: String {
            switch self {
            case .sources: "Continue with manual planning"
            case .review: "Open Today"
            default: "Continue"
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ProgressView(value: Double(step.rawValue + 1), total: Double(Step.allCases.count))
                        .accessibilityLabel("Setup progress")
                        .accessibilityValue("Step \(step.rawValue + 1) of \(Step.allCases.count)")
                }
                switch step {
                case .welcome:
                    Section {
                        Text("Organize assignments, set aside study time, and track your progress on this device.")
                    }
                    ProfileFields(profile: $profile)
                case .sources:
                    ProviderAvailability()
                case .planning:
                    PlanningFields(preferences: $preferences)
                case .review:
                    Section("Workspace") {
                        LabeledContent("Profile", value: profile.name.isEmpty ? "Local workspace" : profile.name)
                            .accessibilityIdentifier("setupReviewProfile")
                        if !profile.institution.isEmpty {
                            LabeledContent("Institution", value: profile.institution)
                        }
                        LabeledContent("Coursework", value: "Manual entry")
                        LabeledContent("Calendar", value: "Pace only")
                    }
                    Section("Study routine") {
                        LabeledContent("Time zone", value: preferences.timeZone.identifier)
                        LabeledContent("Default session", value: "\(preferences.sessionMinutes) min")
                        LabeledContent("Daily limit", value: "\(preferences.dailyLimit) min")
                        LabeledContent("Deadline buffer", value: "\(preferences.bufferMinutes) min")
                    }
                }
            }
            .navigationTitle(step.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if step != .welcome {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Back") { move(-1) }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                Button {
                    if step == .review { finish(profile.cleaned, preferences) }
                    else { move(1) }
                } label: {
                    Text(step.action).frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                if auth.user != nil || auth.preview {
                    Button(auth.preview ? "Exit preview" : "Sign out") { Task { await auth.signOut() } }
                        .font(.footnote)
                }
                if let error = auth.error { Text(error).font(.footnote).foregroundStyle(.red) }
                }
                .padding()
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
                .background(.regularMaterial)
            }
        }
    }

    private func move(_ offset: Int) {
        if let next = Step(rawValue: step.rawValue + offset) { step = next }
    }
}

extension LocalProfile {
    var displayName: String? { name.isEmpty ? nil : name }

    var cleaned: LocalProfile {
        LocalProfile(name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                     institution: institution.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

struct ProfileFields: View {
    @Binding var profile: LocalProfile

    var body: some View {
        Section("Profile · optional") {
            TextField("Display name", text: $profile.name).textContentType(.name)
            TextField("Institution", text: $profile.institution).textContentType(.organizationName)
        }
    }
}

struct ProfileScreen: View {
    @EnvironmentObject private var auth: PaceAuth
    @Binding var plan: StudyPlan
    let reset: () -> Void
    @State private var draft: LocalProfile
    @State private var confirmingReset = false

    init(plan: Binding<StudyPlan>, reset: @escaping () -> Void) {
        _plan = plan
        self.reset = reset
        _draft = State(initialValue: plan.wrappedValue.profile ?? LocalProfile())
    }

    var body: some View {
        Form {
            ProfileFields(profile: $draft)
            Section("Account") {
                LabeledContent("Workspace", value: "On this device")
                if let user = auth.user {
                    LabeledContent("Signed in as", value: user.email ?? "Pace account")
                    Button("Sign out", role: .destructive) { Task { await auth.signOut() } }
                } else {
                    Text("Local preview").foregroundStyle(.secondary)
                    Button("Exit preview") { Task { await auth.signOut() } }
                }
                if let error = auth.error { Text(error).foregroundStyle(.red) }
            }
            Section("Device data") {
                Button("Erase local workspace", role: .destructive) { confirmingReset = true }
            }
        }
        .navigationTitle("Profile & account")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save profile") { plan.profile = draft.cleaned }
                    .disabled(draft.cleaned == (plan.profile ?? LocalProfile()))
            }
        }
        .alert("Erase local workspace?", isPresented: $confirmingReset) {
            Button("Erase workspace", role: .destructive, action: reset)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes this device’s assignments, sessions, study history and preferences. Pace will return to setup.")
        }
    }
}

struct ProviderAvailability: View {
    var body: some View {
        Section("Connections") {
            LabeledContent("Canvas LMS", value: "Account connection unavailable")
            LabeledContent("Outlook Calendar", value: "Account connection unavailable")
            Text("You can enter coursework and schedule study sessions in Pace. Connection controls are in Settings.")
                .foregroundStyle(.secondary)
        }
    }
}

struct ConnectionsScreen: View {
    @EnvironmentObject private var auth: PaceAuth
    @Binding var plan: StudyPlan

    var body: some View {
        Form {
            ProviderAvailability()
            #if DEBUG
            if auth.preview || ProcessInfo.processInfo.environment["PACE_TEST_PLAN"] != nil {
                Section("Personal testing") { CanvasImport(plan: $plan) }
            }
            #endif
        }
        .navigationTitle("Connections")
    }
}

struct PlanningFields: View {
    @Binding var preferences: PlanningPreferences

    var body: some View {
        Section("Time zone") {
            NavigationLink {
                TimeZoneScreen(identifier: $preferences.timeZoneID)
            } label: {
                LabeledContent("Planning time zone", value: preferences.timeZoneID ?? "Device")
            }
        }
        Section("Study availability") {
            Toggle("Use study hours", isOn: enabled(\.studyHours))
            if let hours = preferences.studyHours {
                hoursPickers(hours, key: \.studyHours)
            }
            Toggle("Use quiet hours", isOn: enabled(\.quietHours))
            if let hours = preferences.quietHours {
                hoursPickers(hours, key: \.quietHours)
            }
            Text("Hours repeat daily. An end time earlier than the start crosses midnight.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        Section("Session preferences") {
            Stepper("Default session · \(preferences.sessionMinutes) min",
                    value: $preferences.sessionMinutes, in: 5...180, step: 5)
            Stepper("Break between sessions · \(preferences.breakMinutes ?? 0) min",
                    value: Binding(get: { preferences.breakMinutes ?? 0 }, set: { preferences.breakMinutes = $0 }),
                    in: 0...60, step: 5)
            Stepper("Daily limit · \(preferences.dailyLimit) min",
                    value: $preferences.dailyLimit, in: 30...720, step: 15)
            Stepper("Deadline buffer · \(preferences.bufferMinutes) min",
                    value: $preferences.bufferMinutes, in: 0...360, step: 15)
            Text("Pace flags sessions that fall outside your preferences when you schedule them.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func enabled(_ key: WritableKeyPath<PlanningPreferences, DailyHours?>) -> Binding<Bool> {
        Binding(get: { preferences[keyPath: key] != nil }, set: { enabled in
            preferences[keyPath: key] = enabled
                ? (key == \.studyHours ? DailyHours(start: 8, end: 21) : DailyHours(start: 22, end: 7))
                : nil
        })
    }

    private func hoursPickers(_ hours: DailyHours, key: WritableKeyPath<PlanningPreferences, DailyHours?>) -> some View {
        ForEach([true, false], id: \.self) { isStart in
            Picker(isStart ? "Starts" : "Ends", selection: Binding(
                get: { isStart ? hours.start : hours.end },
                set: { hour in
                    guard var current = preferences[keyPath: key] else { return }
                    if isStart { current.start = hour } else { current.end = hour }
                    preferences[keyPath: key] = current
                }
            )) {
                ForEach(0..<24) { hour in
                    Text(hourLabel(hour)).tag(hour)
                }
            }
        }
    }

    private func hourLabel(_ hour: Int) -> String {
        let calendar = preferences.calendar
        let date = calendar.date(from: DateComponents(year: 2001, month: 1, day: 15, hour: hour)) ?? .now
        return date.formatted(Date.FormatStyle(time: .shortened, timeZone: calendar.timeZone))
    }
}

private struct TimeZoneScreen: View {
    @Binding var identifier: String?
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        List {
            choice("Device time zone", value: nil)
            ForEach(TimeZone.knownTimeZoneIdentifiers.filter {
                search.isEmpty || $0.replacingOccurrences(of: "_", with: " ").localizedStandardContains(search)
            }, id: \.self) { value in
                choice(value.replacingOccurrences(of: "_", with: " "), value: value)
            }
        }
        .searchable(text: $search, prompt: "City or region")
        .navigationTitle("Planning time zone")
    }

    private func choice(_ title: String, value: String?) -> some View {
        Button {
            identifier = value
            dismiss()
        } label: {
            HStack {
                Text(title)
                Spacer()
                if identifier == value { Image(systemName: "checkmark") }
            }
        }
        .accessibilityAddTraits(identifier == value ? [.isSelected] : [])
    }
}

struct ReminderSettings: View {
    @Binding var plan: StudyPlan
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var availability: UNAuthorizationStatus = .notDetermined
    @State private var requesting = false
    @State private var permissionError = false

    var body: some View {
        Form {
            Section("Study sessions") {
                Toggle("Remind me before study sessions", isOn: Binding(
                    get: { plan.studyReminders == true },
                    set: { enabled in
                        if enabled { Task { await enable() } }
                        else { plan.studyReminders = false }
                    }
                ))
                .disabled(requesting)
                Text("Pace can remind you 10 minutes before upcoming study sessions. The notification uses a private title.")
                    .foregroundStyle(.secondary)
            }
            if availability == .denied {
                Section {
                    Text("Allow notifications in iOS Settings to receive study reminders.")
                    Button("Open iOS Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                }
            }
        }
        .navigationTitle("Reminders")
        .task(id: scenePhase) {
            availability = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        }
        .alert("Couldn’t enable reminders", isPresented: $permissionError) {
            Button("OK", role: .cancel) {}
        }
    }

    private func enable() async {
        requesting = true
        defer { requesting = false }
        let center = UNUserNotificationCenter.current()
        do {
            plan.studyReminders = try await center.requestAuthorization(options: [.alert, .sound])
            availability = await center.notificationSettings().authorizationStatus
        } catch {
            permissionError = true
        }
    }
}

struct StudyReminder: Hashable {
    private static let prefix = "pace-study-"
    let id: String
    let startsAt: Date

    static func upcoming(for plan: StudyPlan?) -> [Self] {
        guard let plan, plan.studyReminders == true else { return [] }
        let earliest = Date.now.addingTimeInterval(600)
        return plan.activeSessions.filter {
            $0.startsAt > earliest && !plan.completed.contains($0.id) && $0.publicationStatus != .proposed
        }
        .sorted { $0.startsAt < $1.startsAt }
        .prefix(60)
        .map { StudyReminder(id: prefix + $0.id, startsAt: $0.startsAt) }
    }

    @MainActor
    static func reconcile(_ reminders: [Self]) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        guard !Task.isCancelled else { return }
        let obsolete = pending.filter { request in
            request.identifier.hasPrefix(prefix) && !reminders.contains { $0.id == request.identifier }
        }
        center.removePendingNotificationRequests(withIdentifiers: obsolete.map(\.identifier))

        for reminder in reminders {
            guard !Task.isCancelled else { return }
            let delay = reminder.startsAt.timeIntervalSinceNow - 600
            guard delay > 0 else { continue }
            let content = UNMutableNotificationContent()
            content.title = "Study session soon"
            content.body = "Open Pace to see what’s planned."
            content.sound = .default
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
            do {
                try await center.add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
            } catch {
                // The system can revoke permission after the settings check.
                // Keep the user's preference and reconcile when the app becomes active.
                return
            }
        }
    }
}
