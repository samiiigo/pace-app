import SwiftUI

private struct AssignmentRoute: Hashable {
    let id: InboxAssignment.ID
    var sessionID: StudyTask.ID?
}

enum PaceTab: String, CaseIterable {
    case today = "Today", inbox = "Inbox", week = "Week", settings = "Settings"
    var icon: String {
        switch self {
        case .today: "checkmark.square.fill"
        case .inbox: "tray"
        case .week: "calendar.day.timeline.left"
        case .settings: "gearshape"
        }
    }
}

struct AppRouter: View {
    @Environment(\.calendar) private var calendar
    @Environment(\.scenePhase) private var scenePhase
    @Binding var plan: StudyPlan
    let resetWorkspace: () -> Void
    @State private var today = Date.now
    private var activeFocus: ActiveFocus? { plan.activeFocus }
    @State private var showingFocus = false
    @State private var showingActivity = false
    @State private var tab: PaceTab = .today
    @AppStorage("paceAppearance") private var appearance = "System"

    @State private var assignmentRoute: AssignmentRoute?
    @State private var day = Date.now

    private var tasks: [StudyTask] { plan.sessions.sorted { $0.startsAt < $1.startsAt } }
    private var nextToday: StudyTask? {
        plan.activeSessions.first { calendar.isDate($0.startsAt, inSameDayAs: today) && !plan.completed.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $tab) {
                ForEach(PaceTab.allCases, id: \.self) { item in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            if activeFocus != nil && (item != .today || nextToday == nil) {
                                Button("Return to Focus", systemImage: "timer") { showingFocus = true }
                                    .controlSize(.large)
                                    .paceButton(prominent: true)
                            }
                            tabContent(item)
                        }
                        .padding(20)
                        .frame(maxWidth: 620)
                        .frame(maxWidth: .infinity)
                    }
                    .background(Color(uiColor: .systemGroupedBackground))
                    .tabItem { Label(item.rawValue, systemImage: item.icon) }
                    .tag(item)
                }
            }
            .onChange(of: tab) { _, selection in
                if selection == .today { day = today }
            }
            .navigationTitle(tab.rawValue)
            .toolbar(tab == .week ? .visible : .hidden, for: .navigationBar)
            .toolbar {
                if tab == .week {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Settings", systemImage: "gearshape") { tab = .settings }
                    }
                }
            }
            .navigationDestination(isPresented: $showingActivity) {
                ActivityView(lastSync: plan.lastSync, today: today, recordedEffort: plan.recordedEffort)
            }
            .navigationDestination(item: $assignmentRoute, destination: assignmentDetail)
        }
        .fullScreenCover(isPresented: $showingFocus) {
            let current = plan.inboxAssignments.first { $0.id == plan.activeFocus?.target.assignmentID }
            FocusView(guide: current.map { plan.guide(for: $0) }, focus: $plan.activeFocus, onSave: recordEffort)
        }
        .preferredColorScheme(appearance == "Light" ? .light : appearance == "Dark" ? .dark : nil)
        .tint(.blue)
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            today = .now
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { today = .now }
        }
    }

    @ViewBuilder
    private func tabContent(_ item: PaceTab) -> some View {
        switch item {
        case .today:
            TodayView(
                plan: plan, today: today, activeFocus: activeFocus,
                onFocus: { startFocus(FocusTarget(task: $0)) },
                onSelect: openAssignment,
                onInbox: { tab = .inbox },
                onToggleSession: { id in
                    if plan.completed.contains(id) { plan.completed.remove(id) }
                    else { plan.completed.insert(id) }
                },
                onWeek: {
                    day = today
                    tab = .week
                },
                onActivity: { showingActivity = true },
                onBookBuffer: { session in
                    if plan.conflict?.suggestedSession.id == session.id { plan.placeSuggestion() }
                }
            )
        case .inbox:
            InboxView(
                plan: $plan, now: today,
                onSelect: { assignmentRoute = AssignmentRoute(id: $0.id) }
            )
        case .week:
            WeekView(day: $day, plan: $plan,
                     onSelect: openAssignment, onAssignment: { assignmentRoute = AssignmentRoute(id: $0) })
        case .settings:
            SettingsView(
                appearance: $appearance, plan: $plan, resetWorkspace: resetWorkspace,
                onActivity: { showingActivity = true }
            )
        }
    }

    private func openAssignment(_ session: StudyTask) {
        assignmentRoute = AssignmentRoute(id: session.assignmentID, sessionID: session.id)
    }

    @ViewBuilder
    private func assignmentDetail(_ route: AssignmentRoute) -> some View {
        if let assignment = plan.inboxAssignments.first(where: { $0.id == route.id }) {
            let sessions = tasks.filter { $0.assignmentID == route.id }
            let remaining = sessions.filter { !plan.completed.contains($0.id) }
            let focusSession = remaining.first { $0.id == route.sessionID } ?? remaining.first
            let stored = plan.assignments.contains { $0.id == route.id }
            AssignmentDetail(
                assignment: assignment, plan: $plan,
                sessions: sessions,
                edits: Binding(
                    get: { plan.assignmentEdits[route.id] ?? AssignmentEdits() },
                    set: { plan.assignmentEdits[route.id] = $0 }
                ),
                onStepFocus: { startFocus(FocusTarget(step: $0, assignment: assignment)) },
                onSessionFocus: {
                    if let focusSession {
                        startFocus(FocusTarget(task: focusSession))
                    } else {
                        let minutes = plan.assignmentEdits[route.id]?.estimateMinutes ?? assignment.estimatedTotal
                        startFocus(FocusTarget(assignment: assignment, minutes: minutes))
                    }
                },
                onResumeFocus: activeFocus == nil ? nil : { showingFocus = true },
                onToggleCompletion: stored ? { toggleCompletion(route.id) } : nil,
                onReviewPlan: {
                    day = focusSession?.startsAt ?? sessions.first?.startsAt ?? assignment.dueAt ?? today
                    assignmentRoute = nil
                    tab = .week
                }
            )
        } else {
            ContentUnavailableView("Assignment unavailable", systemImage: "doc")
        }
    }

    private func startFocus(_ target: FocusTarget) {
        if activeFocus == nil { plan.activeFocus = ActiveFocus(target: target) }
        showingFocus = activeFocus != nil
    }

    private func recordEffort(minutes: Int, measuredSeconds: Int?) {
        guard let target = activeFocus?.target else { return }
        let entry = FocusEffort(
            assignmentID: target.assignmentID, sessionID: target.sessionID, stepID: target.stepID,
            title: target.title, loggedAt: .now, minutes: minutes,
            plannedMinutes: target.plannedMinutes, measuredSeconds: measuredSeconds
        )
        var updated = plan
        updated.recordedEffort.insert(entry, at: 0)
        updated.activeFocus = nil
        plan = updated
        guard plan.recordedEffort.first?.id == entry.id else { return }
        showingFocus = false
    }

    private func toggleCompletion(_ id: String) {
        guard let index = plan.assignments.firstIndex(where: { $0.id == id }) else { return }
        plan.assignments[index].isCompleted.toggle()
        assignmentRoute = nil
    }
}
