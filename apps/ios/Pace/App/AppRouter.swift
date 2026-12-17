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
    @Environment(\.colorScheme) private var scheme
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

    private var usesCustomHeader: Bool { tab == .today || tab == .inbox }
    private var palette: TodayPalette { TodayPalette(scheme: scheme) }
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
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    tabContent
                }
                .padding(.horizontal, 20)
                .padding(.top, usesCustomHeader ? 24 : 12)
                .padding(.bottom, 24)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .id(tab)
            .background(usesCustomHeader ? palette.background : Color(uiColor: .systemGroupedBackground))
            .toolbar(usesCustomHeader ? .hidden : .visible, for: .navigationBar)
            .navigationTitle(tab.rawValue)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { tab = .settings } label: {
                        Image(systemName: "gearshape").font(.system(size: 22))
                            .frame(width: 44, height: 44)
                    }.accessibilityLabel("Settings")
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                tabBar
            }
            .navigationDestination(item: $assignmentRoute, destination: assignmentDetail)
        }
        .sheet(isPresented: $showingActivity) { activity }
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
    private var tabContent: some View {
        switch tab {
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
            WeekStrip(day: $day, tasks: tasks)
            Text(day, format: .dateTime.weekday(.wide).month(.wide).day()).font(.title2.bold())
            TaskGroup(tasks: tasks.filter { calendar.isDate($0.startsAt, inSameDayAs: day) }, completed: $plan.completed, onSelect: openAssignment)
        case .settings:
            Text("Appearance").font(.title2.bold())
            VStack(spacing: 0) {
                ForEach(["System", "Light", "Dark"], id: \.self) { mode in
                    Button {
                        appearance = mode
                    } label: {
                        HStack {
                            Text(mode).foregroundStyle(.primary)
                            Spacer()
                            if appearance == mode { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                        }.padding(16)
                    }
                    .accessibilityAddTraits(appearance == mode ? .isSelected : [])
                    if mode != "Dark" { Divider().padding(.leading, 16) }
                }
            }.paceCard()
            Text("Connections").font(.title2.bold())
            VStack(spacing: 0) {
                connectionRow("Canvas")
                Divider().padding(.leading, 16)
                connectionRow("Calendar")
            }.paceCard()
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
                sourceTab: tab,
                sessions: sessions,
                edits: Binding(
                    get: { assignmentEdits[route.id] ?? AssignmentEdits() },
                    set: { assignmentEdits[route.id] = $0 }
                ),
                onBack: { assignmentRoute = nil },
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

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(PaceTab.allCases, id: \.self) { item in
                Button {
                    tab = item
                    if item == .today { day = today }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon)
                            .font(.system(size: 18, weight: .medium))
                            .accessibilityHidden(true)
                        Text(item.rawValue).font(.caption.weight(.medium))
                    }
                    .foregroundStyle(tab == item ? palette.accent : palette.secondary)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(tab == item ? palette.selection : Color.clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
        }
        .padding(4)
        .background(palette.card, in: Capsule())
        .overlay { Capsule().strokeBorder(palette.border) }
        .shadow(color: .black.opacity(0.10), radius: 5, y: 3)
        .frame(maxWidth: 580)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

    private var activity: some View {
        NavigationStack {
            List {
                Section("Sync history") {
                    if let lastSync = plan.lastSync {
                        LabeledContent("Last successful sync") {
                            Text(lastSync, format: .dateTime.month().day().hour().minute())
                        }
                    } else {
                        Text("No sync activity yet").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { showingActivity = false }
                }
            }
        }
    }

    private func connectionRow(_ name: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text("Not connected").foregroundStyle(.secondary)
        }.padding(16)
    }
}
