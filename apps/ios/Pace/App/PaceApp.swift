import SwiftUI

@main
struct PaceApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var plan: StudyPlan?
    @State private var storageError = false

    private var testPlanID: UUID? {
        #if DEBUG
        ProcessInfo.processInfo.environment["PACE_TEST_PLAN"].flatMap(UUID.init(uuidString:))
        #else
        nil
        #endif
    }

    private var file: URL {
        let name = testPlanID?.uuidString ?? "study-plan-v1"
        return URL.applicationSupportDirectory.appending(path: name + ".json")
    }

    private func load() {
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
        } catch { storageError = true }
    }

    @discardableResult
    private func save(_ value: StudyPlan) -> Bool {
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
        if testPlanID == nil {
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
        let reminderUpdate = ReminderUpdate(workspaceLoaded: plan != nil, phase: scenePhase,
                                            reminders: StudyReminder.upcoming(for: plan))
        WindowGroup {
            Group {
                if let plan {
                    if plan.setupComplete == true || skipSetupForTests {
                        AppRouter(plan: Binding(get: { self.plan ?? plan }, set: { save($0) }), resetWorkspace: reset)
                            .environment(\.calendar, (plan.preferences ?? PlanningPreferences()).calendar)
                            .environment(\.timeZone, (plan.preferences ?? PlanningPreferences()).timeZone)
                    } else {
                        WorkspaceSetup(profile: plan.profile ?? LocalProfile(),
                                       preferences: plan.preferences ?? PlanningPreferences()) { profile, preferences in
                            var updated = plan
                            updated.profile = profile
                            updated.preferences = preferences
                            updated.setupComplete = true
                            save(updated)
                        }
                    }
                } else {
                    Button("Retry loading plan", action: load).onAppear(perform: load)
                }
            }
            .task(id: reminderUpdate) {
                if reminderUpdate.phase == .active && reminderUpdate.workspaceLoaded && testPlanID == nil {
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
