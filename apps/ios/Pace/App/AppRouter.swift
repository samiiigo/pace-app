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
    @State private var today = Date.now
    @State private var activeFocus: ActiveFocus?
    @State private var showingFocus = false
    @State private var showingActivity = false
    @State private var tab: PaceTab = .today
    @AppStorage("paceAppearance") private var appearance = "System"
    @AppStorage("paceManualAssignments") private var manualData = Data()
    @AppStorage("paceAssignmentEdits") private var editsData = Data()
    @AppStorage("paceFocusEffort") private var effortData = Data()
    @State private var assignmentRoute: AssignmentRoute?
    @State private var day = Date.now

    private var tasks: [StudyTask] { plan.sessions.sorted { $0.startsAt < $1.startsAt } }
    private var nextToday: StudyTask? {
        tasks.first { calendar.isDate($0.startsAt, inSameDayAs: today) && !plan.completed.contains($0.id) }
    }

    private var manual: [InboxAssignment] {
        get { (try? JSONDecoder().decode([InboxAssignment].self, from: manualData)) ?? [] }
        nonmutating set {
            if let data = try? JSONEncoder().encode(newValue) { manualData = data }
        }
    }

    private var assignmentEdits: [InboxAssignment.ID: AssignmentEdits] {
        get { (try? JSONDecoder().decode([InboxAssignment.ID: AssignmentEdits].self, from: editsData)) ?? [:] }
        nonmutating set {
            if let data = try? JSONEncoder().encode(newValue) { editsData = data }
        }
    }

    private var recordedEffort: [FocusEffort] {
        (try? JSONDecoder().decode([FocusEffort].self, from: effortData)) ?? []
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
                ActivityView(lastSync: plan.lastSync, today: today, recordedEffort: recordedEffort)
            }
            .navigationDestination(item: $assignmentRoute, destination: assignmentDetail)
        }
        .fullScreenCover(isPresented: $showingFocus) {
            FocusView(focus: $activeFocus, onSave: recordEffort)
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
                onWeek: {
                    day = today
                    tab = .week
                },
                onActivity: { showingActivity = true },
                onBookBuffer: { session in
                    guard plan.conflict?.suggestedSession.id == session.id else { return }
                    if !plan.sessions.contains(where: { $0.id == session.id }) {
                        plan.sessions.append(session)
                    }
                    plan.conflict = nil
                }
            )
        case .inbox:
            InboxView(
                plan: plan, now: today, assignmentEdits: assignmentEdits,
                onSelect: { assignmentRoute = AssignmentRoute(id: $0.id) },
                manual: Binding(get: { manual }, set: { manual = $0 })
            )
        case .week:
            WeekView(day: $day, plan: $plan, manual: Binding(get: { manual }, set: { manual = $0 }),
                     onSelect: openAssignment, onAssignment: { assignmentRoute = AssignmentRoute(id: $0) })
        case .settings:
            SettingsView(
                appearance: $appearance, plan: plan, manualAssignments: manual,
                assignmentEdits: assignmentEdits,
                onActivity: { showingActivity = true }
            )
        }
    }

    private func openAssignment(_ session: StudyTask) {
        assignmentRoute = AssignmentRoute(id: session.assignmentID, sessionID: session.id)
    }

    @ViewBuilder
    private func assignmentDetail(_ route: AssignmentRoute) -> some View {
        if let assignment = (plan.inboxAssignments + manual).first(where: { $0.id == route.id }) {
            let sessions = tasks.filter { $0.assignmentID == route.id }
            let remaining = sessions.filter { !plan.completed.contains($0.id) }
            let focusSession = remaining.first { $0.id == route.sessionID } ?? remaining.first
            let isManual = manual.contains { $0.id == route.id }
            AssignmentDetail(
                assignment: assignment,
                sessions: sessions,
                edits: Binding(
                    get: { assignmentEdits[route.id] ?? AssignmentEdits() },
                    set: { assignmentEdits[route.id] = $0 }
                ),
                onStepFocus: { startFocus(FocusTarget(step: $0, assignment: assignment)) },
                onSessionFocus: focusSession.map { session in { startFocus(FocusTarget(task: session)) } },
                onResumeFocus: activeFocus == nil ? nil : { showingFocus = true },
                onToggleCompletion: isManual ? { toggleManualCompletion(route.id) } : nil,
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
        if activeFocus == nil { activeFocus = ActiveFocus(target: target) }
        showingFocus = true
    }

    private func recordEffort(minutes: Int, measuredSeconds: Int?) {
        guard let target = activeFocus?.target else { return }
        let entry = FocusEffort(
            assignmentID: target.assignmentID, sessionID: target.sessionID, stepID: target.stepID,
            title: target.title, loggedAt: .now, minutes: minutes,
            plannedMinutes: target.plannedMinutes, measuredSeconds: measuredSeconds
        )
        guard let data = try? JSONEncoder().encode([entry] + recordedEffort) else { return }
        effortData = data
        showingFocus = false
        activeFocus = nil
    }

    private func toggleManualCompletion(_ id: InboxAssignment.ID) {
        var assignments = manual
        guard let index = assignments.firstIndex(where: { $0.id == id }) else { return }
        assignments[index].isCompleted.toggle()
        manual = assignments
        assignmentRoute = nil
    }
}
