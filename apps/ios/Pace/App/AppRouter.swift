import SwiftUI

enum PaceTab: String, CaseIterable {
    case today = "Today", inbox = "Inbox", week = "Week", settings = "Settings"
    var icon: String {
        switch self {
        case .today: "checkmark.square"
        case .inbox: "tray"
        case .week: "calendar"
        case .settings: "gearshape"
        }
    }
}

struct AppRouter: View {
    @State private var tab: PaceTab = .today
    @AppStorage("paceAppearance") private var appearance = "System"
    @State private var completed: Set<Int> = []
    @State private var selectedTask: StudyTask?
    @State private var focusedTask: StudyTask?
    @State private var day = 2
    @State private var filter = "All"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    tabContent
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 24)
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity)
            }
            .background(Color(uiColor: .systemGroupedBackground))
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
        }
        .sheet(item: $selectedTask) { task in
            AssignmentDetail(task: task) {
                selectedTask = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { focusedTask = task }
            }
        }
        .sheet(item: $focusedTask) { task in FocusView(task: task) }
        .preferredColorScheme(appearance == "Light" ? .light : appearance == "Dark" ? .dark : nil)
        .tint(.blue)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case .today:
            TodayView(completed: $completed, day: $day, onSelect: { selectedTask = $0 }, onFocus: { focusedTask = $0 }, onWeek: { tab = .week })
        case .inbox:
            Picker("Filter assignments", selection: $filter) {
                ForEach(["All", "Incomplete", "Completed"], id: \.self) { Text($0) }
            }
            .pickerStyle(.segmented)
            Text("Assignments").font(.title2.bold())
            TaskGroup(tasks: StudyTask.samples.filter { task in
                filter == "All" || (filter == "Completed" ? completed.contains(task.id) : !completed.contains(task.id))
            }, completed: $completed, onSelect: { selectedTask = $0 })
        case .week:
            WeekStrip(day: $day)
            Text("\(WeekStrip.days[day]), December \(14 + day)").font(.title2.bold())
            TaskGroup(tasks: day == 2 ? StudyTask.samples : [], completed: $completed, onSelect: { selectedTask = $0 })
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

    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(PaceTab.allCases, id: \.self) { item in
                Button {
                    tab = item
                    if item == .today { day = 2 }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.icon).font(.system(size: 21, weight: .medium))
                        Text(item.rawValue).font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(tab == item ? Color.accentColor : Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(tab == item ? Color.accentColor.opacity(0.12) : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
        }
        .padding(6)
        .background(.regularMaterial, in: Capsule())
        .overlay { Capsule().strokeBorder(Color(uiColor: .separator).opacity(0.15)) }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func connectionRow(_ name: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text("Not connected").foregroundStyle(.secondary)
        }.padding(16)
    }
}
