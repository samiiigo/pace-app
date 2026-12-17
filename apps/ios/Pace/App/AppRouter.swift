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
    @State private var todayFocus = TodayFocus()
    @State private var showingActivity = false
    @State private var tab: PaceTab = .today
    @AppStorage("paceAppearance") private var appearance = "System"
    @AppStorage("paceManualAssignments") private var manualData = Data()
    @AppStorage("paceAssignmentEdits") private var editsData = Data()
    @State private var assignmentRoute: AssignmentRoute?
    @State private var focusedTask: StudyTask?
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

    var body: some View {
        NavigationStack {
            TabView(selection: $tab) {
                ForEach(PaceTab.allCases, id: \.self) { item in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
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
                ActivityView(lastSync: plan.lastSync, today: today)
            }
            .navigationDestination(item: $assignmentRoute, destination: assignmentDetail)
        }
        .sheet(item: $focusedTask) { task in FocusView(task: task) }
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
                plan: plan, today: today, focus: $todayFocus,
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
                onSessionFocus: focusSession.map { session in { startSession(session) } },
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

    private func startSession(_ session: StudyTask) {
        assignmentRoute = nil
        if tab == .today && session.id == nextToday?.id {
            if !todayFocus.isRunning(for: session, at: .now) { todayFocus.toggle(session) }
        } else {
            focusedTask = session
        }
    }

    private func toggleManualCompletion(_ id: InboxAssignment.ID) {
        var assignments = manual
        guard let index = assignments.firstIndex(where: { $0.id == id }) else { return }
        assignments[index].isCompleted.toggle()
        manual = assignments
        assignmentRoute = nil
    }
}
