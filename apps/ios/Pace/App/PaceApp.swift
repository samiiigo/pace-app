import SwiftUI

@main
struct PaceApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var auth = PaceAuth()
    @State private var planOwner: String?
    @State private var plan: StudyPlan?
    @State private var storageError = false

    private var testPlanID: UUID? {
        #if DEBUG
        ProcessInfo.processInfo.environment["PACE_TEST_PLAN"].flatMap(UUID.init(uuidString:))
        #else
        nil
        #endif
    }

    private var owner: String? {
        if let testPlanID { return "test-" + testPlanID.uuidString }
        if let user = auth.user { return "account-" + user.id.uuidString }
        return auth.preview ? "preview" : nil
    }

    private var file: URL {
        let name = testPlanID?.uuidString ?? auth.user.map { "study-plan-v1-account-" + $0.id.uuidString } ?? "study-plan-v1"
        return URL.applicationSupportDirectory.appending(path: name + ".json")
    }

    private func load() {
        guard let owner else { return }
        plan = nil
        planOwner = nil
        do {
            try FileManager.default.createDirectory(at: URL.applicationSupportDirectory,
                                                    withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: file.path) {
                plan = try JSONDecoder().decode(StudyPlan.self, from: Data(contentsOf: file))
            } else {
                var initial = StudyPlan()
                if file.lastPathComponent == "study-plan-v1.json" {
                    let defaults = UserDefaults.standard
                    let decoder = JSONDecoder()
                    if let data = defaults.data(forKey: "paceManualAssignments") {
                        initial.assignments = try decoder.decode([InboxAssignment].self, from: data)
                    }
                    if let data = defaults.data(forKey: "paceAssignmentEdits") {
                        initial.assignmentEdits = try decoder.decode([String: AssignmentEdits].self, from: data)
                    }
                    if let data = defaults.data(forKey: "paceFocusEffort") {
                        initial.recordedEffort = try decoder.decode([FocusEffort].self, from: data)
                    }
                }
                plan = initial
            }
            planOwner = owner
        } catch { storageError = true }
    }

    @discardableResult
    private func save(_ value: StudyPlan) -> Bool {
        guard let owner, planOwner == owner else { return false }
        do {
            try JSONEncoder().encode(value).write(to: file, options: [.atomic, .completeFileProtection])
            plan = value
            return true
        } catch {
            storageError = true
            return false
        }
    }

    private var skipSetupForTests: Bool {
        testPlanID != nil && ProcessInfo.processInfo.environment["PACE_TEST_SKIP_SETUP"] == "1"
    }

    private func reset() {
        guard save(StudyPlan()) else { return }
        if testPlanID == nil && auth.preview {
            for key in ["paceManualAssignments", "paceAssignmentEdits", "paceFocusEffort",
                        "paceAppearance", "pacePrivateCalendarTitles"] {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    private struct ReminderUpdate: Equatable {
        let workspaceLoaded: Bool
        let phase: ScenePhase
        let reminders: [StudyReminder]
    }

    var body: some Scene {
        let reminderUpdate = ReminderUpdate(workspaceLoaded: plan != nil && planOwner == owner, phase: scenePhase,
                                            reminders: StudyReminder.upcoming(for: planOwner == owner && owner != nil ? plan : nil))
        WindowGroup {
            Group {
                if owner == nil {
                    if auth.loading { ProgressView("Opening Pace…") }
                    else { AuthScreen(auth: auth) }
                } else if let plan, let owner, planOwner == owner {
                    if plan.setupComplete == true || skipSetupForTests {
                        AppRouter(plan: Binding(get: { self.owner == owner ? self.plan ?? plan : plan }, set: { if self.owner == owner { save($0) } }), resetWorkspace: { if self.owner == owner { reset() } })
                            .environment(\.calendar, (plan.preferences ?? PlanningPreferences()).calendar)
                            .environment(\.timeZone, (plan.preferences ?? PlanningPreferences()).timeZone)
                    } else {
                        WorkspaceSetup(profile: plan.profile ?? LocalProfile(),
                                       preferences: plan.preferences ?? PlanningPreferences()) { profile, preferences in
                            guard self.owner == owner else { return }
                            var updated = plan
                            updated.profile = profile
                            updated.preferences = preferences
                            updated.setupComplete = true
                            save(updated)
                        }
                    }
                } else {
                    Button("Retry loading plan", action: load)
                }
            }
            .environmentObject(auth)
            .task {
                if testPlanID == nil { await auth.restore() }
            }
            .task(id: owner) {
                if owner != nil { load() }
                else { plan = nil; planOwner = nil }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active && testPlanID == nil && auth.user != nil { Task { await auth.restore() } }
            }
            .task(id: reminderUpdate) {
                if reminderUpdate.phase == .active && testPlanID == nil {
                    await StudyReminder.reconcile(reminderUpdate.reminders)
                }
            }
            .alert("Couldn’t access your plan", isPresented: $storageError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your saved plan was left unchanged. Check device storage and try again.")
            }
        }
    }
}

extension StudyPlan {
    mutating func upsert(_ item: InboxAssignment) {
        if let index = assignments.firstIndex(where: { $0.id == item.id }) {
            assignments[index] = item
        } else {
            assignments.append(item)
        }
        for index in sessions.indices where sessions[index].assignmentID == item.id {
            if sessions[index].id.hasPrefix("local-") { sessions[index].title = item.title }
            sessions[index].assignment = item.title
            sessions[index].course = item.course
            sessions[index].dueAt = item.dueAt
        }
    }

    mutating func placeSuggestion() {
        guard let task = conflict?.suggestedSession else { return }
        if !sessions.contains(where: { $0.id == task.id }) {
            sessions.append(task)
            if let index = assignments.firstIndex(where: { $0.id == task.assignmentID }),
               let minutes = assignments[index].unscheduledMinutes {
                assignments[index].unscheduledMinutes = max(0, minutes - task.minutes)
            }
        }
        conflict = nil
    }

    var activeSessions: [StudyTask] {
        let finished = Set(assignments.filter(\.isCompleted).map(\.id))
        return sessions.filter { !finished.contains($0.assignmentID) }
    }
}
