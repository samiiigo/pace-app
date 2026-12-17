import Combine
import SwiftUI

struct StudyTask: Identifiable, Codable {
    let id: String
    let assignmentID: String
    let title: String
    let course: String
    let assignment: String
    let minutes: Int
    let startsAt: Date
    let dueAt: Date?
    let steps: [String]
    let paceAdjustmentPercent: Int?
    var isPinned: Bool? = nil
    let publicationStatus: PublicationStatus?

    enum PublicationStatus: String, Codable {
        case proposed = "Proposed"
        case published = "Published"

        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer().decode(String.self).lowercased()
            switch value {
            case "proposed": self = .proposed
            case "published": self = .published
            default:
                throw DecodingError.dataCorrupted(.init(
                    codingPath: decoder.codingPath, debugDescription: "Unknown session publication status"
                ))
            }
        }
    }

    var time: String {
        let end = startsAt.addingTimeInterval(Double(max(0, minutes)) * 60)
        return Date.IntervalFormatStyle(date: .omitted, time: .shortened).format(startsAt..<end)
    }
}

struct ScheduleConflict: Decodable {
    let shortageMinutes: Int
    let reason: String
    let suggestedSession: StudyTask
}

struct BusyEvent: Identifiable {
    let id: String
    let title: String
    let interval: DateInterval
}

struct StudyPlan {
    var busyEvents: [BusyEvent] = []
    var assignments: [InboxAssignment] = []
    var sessions: [StudyTask] = []
    var completed: Set<StudyTask.ID> = []
    var conflict: ScheduleConflict?
    var lastSync: Date?
}

extension View {
    @ViewBuilder
    func paceCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 24)
        if #available(iOS 26, *) {
            clipShape(shape).glassEffect(.regular, in: shape)
        } else {
            clipShape(shape).background(.regularMaterial, in: shape)
        }
    }

    @ViewBuilder
    func paceButton(prominent: Bool = false) -> some View {
        if #available(iOS 26, *) {
            if prominent { buttonStyle(.glassProminent) }
            else { buttonStyle(.glass) }
        } else {
            if prominent { buttonStyle(.borderedProminent) }
            else { buttonStyle(.bordered) }
        }
    }
}

struct CourseIcon: View {
    let task: StudyTask
    var body: some View {
        Image(systemName: "book")
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(Color.accentColor)
            .frame(width: 44, height: 44)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            .accessibilityHidden(true)
    }
}

struct TodayPalette {
    let scheme: ColorScheme

    var background: Color { Color(uiColor: .systemGroupedBackground) }
    var secondary: Color { color(0x5E5E66, 0xA0A0A8) }
    var border: Color { color(0xE5E5EA, 0x2C2C2E) }
    var accent: Color { color(0x0066D6, 0x409CFF) }
    var success: Color { color(0x0D4722, 0xB8ECC8) }
    var successBackground: Color { color(0xE6F4EA, 0x143822) }
    var warning: Color { color(0x5C3500, 0xFFE0A9) }
    var warningBackground: Color { color(0xFFF3DC, 0x422C11) }
    var timer: Color { color(0x7A120B, 0xFFDAD6) }
    var timerBackground: Color { color(0xFFEBEA, 0x5C120D) }

    private func color(_ light: UInt32, _ dark: UInt32) -> Color {
        let hex = scheme == .dark ? dark : light
        return Color(
            red: Double((hex >> 16) & 255) / 255,
            green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255
        )
    }
}

struct TodayFocus {
    private var taskID: StudyTask.ID?
    private var deadline: Date?
    private var pausedSeconds: Int?

    func remaining(for task: StudyTask, at date: Date) -> Int? {
        guard taskID == task.id else { return nil }
        if let deadline {
            return max(0, Int(ceil(deadline.timeIntervalSince(date))))
        }
        return pausedSeconds
    }

    func isRunning(for task: StudyTask, at date: Date) -> Bool {
        taskID == task.id && (deadline.map { $0 > date } ?? false)
    }

    mutating func toggle(_ task: StudyTask, at date: Date = .now) {
        if isRunning(for: task, at: date) {
            pausedSeconds = remaining(for: task, at: date)
            deadline = nil
        } else {
            let seconds = remaining(for: task, at: date) ?? 0
            taskID = task.id
            pausedSeconds = nil
            deadline = date.addingTimeInterval(seconds > 0 ? Double(seconds) : Double(task.minutes) * 60)
        }
    }
}

struct TodayView: View {
    let plan: StudyPlan
    let today: Date
    @Binding var focus: TodayFocus
    let onSelect: (StudyTask) -> Void
    let onWeek: () -> Void
    let onActivity: () -> Void
    let onBookBuffer: (StudyTask) -> Void

    @Environment(\.calendar) private var calendar
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .largeTitle) private var headingSize = 32.0
    @ScaledMetric(relativeTo: .headline) private var titleSize = 18.0
    @ScaledMetric(relativeTo: .body) private var bodySize = 15.0
    @ScaledMetric(relativeTo: .subheadline) private var labelSize = 14.0
    @ScaledMetric(relativeTo: .caption) private var captionSize = 12.0

    private var palette: TodayPalette { TodayPalette(scheme: scheme) }
    private var tasks: [StudyTask] { plan.sessions.sorted { $0.startsAt < $1.startsAt } }
    private var todaysTasks: [StudyTask] { tasks.filter { calendar.isDate($0.startsAt, inSameDayAs: today) } }
    private var next: StudyTask? { todaysTasks.first { !plan.completed.contains($0.id) } }
    private var upcoming: [StudyTask] {
        let start = calendar.startOfDay(for: today)
        return tasks.filter {
            $0.startsAt > start && !calendar.isDate($0.startsAt, inSameDayAs: start)
                && !plan.completed.contains($0.id)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            header
            if let next {
                upNext(next)
            } else {
                emptyToday
            }
            if let conflict = plan.conflict {
                scheduleCheck(conflict)
            }
            if !upcoming.isEmpty {
                upcomingSessions
            }
        }
        .buttonStyle(.plain)
    }

    private var emptyToday: some View {
        let finished = !todaysTasks.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            Label(finished ? "All sessions complete" : "No sessions today",
                  systemImage: finished ? "checkmark.circle" : "calendar")
                .foregroundStyle(palette.accent)
                .font(.system(size: titleSize, weight: .semibold))
            if !finished {
                Text("Scheduled study sessions will appear here.")
                    .font(.system(size: bodySize))
                    .foregroundStyle(palette.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paceCard()
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        todayTitle
                        syncBadge
                    }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 4) {
                        todayTitle
                        syncBadge
                    }
                }
                Spacer(minLength: 0)
                headerButton("View activity and sync log", icon: "clock.arrow.circlepath", action: onActivity)
            }
            let date = today.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
            let minutes = todaysTasks.reduce(0) { $0 + $1.minutes }
            Text(todaysTasks.isEmpty ? date : "\(date) · \(minutes) min planned")
                .font(.system(size: labelSize, weight: .semibold))
                .foregroundStyle(palette.secondary)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var todayTitle: some View {
        Text("Today")
            .font(.system(size: headingSize, weight: .bold))
            .tracking(-0.4)
            .accessibilityIdentifier("todayTitle")
            .accessibilityAddTraits(.isHeader)
    }

    private var syncBadge: some View {
        Group {
            if let lastSync = plan.lastSync {
                TimelineView(.everyMinute) { context in
                    let minutes = max(0, Int(context.date.timeIntervalSince(lastSync) / 60))
                    let status = minutes < 60
                        ? (minutes == 0 ? "Synced just now" : "Synced \(minutes)m ago")
                        : "Synced \(lastSync.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))"
                    badge(status, icon: "checkmark.circle",
                          foreground: palette.success, background: palette.successBackground)
                }
            } else {
                badge("No sync history", icon: "clock",
                      foreground: palette.secondary, background: palette.border)
            }
        }
    }

    private func headerButton(_ label: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(palette.accent)
        }
        .buttonBorderShape(.circle)
        .controlSize(.large)
        .paceButton()
        .accessibilityLabel(label)
    }

    private func upNext(_ task: StudyTask) -> some View {
        VStack(spacing: 8) {
            HStack {
                sectionLabel("Up next")
                Spacer()
                Text(task.time).font(.system(size: labelSize, design: .monospaced))
                    .foregroundStyle(palette.secondary)
            }
            .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("\(task.course) · \(task.assignment)").fontWeight(.semibold)
                            .foregroundStyle(palette.accent)
                        if let due = task.dueAt {
                            Text("Due \(due.formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
                                .foregroundStyle(palette.secondary)
                        }
                    }.font(.system(size: captionSize))
                    Text(task.title).font(.system(size: titleSize, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }

                let remaining = tasks.filter {
                    $0.assignmentID == task.assignmentID && !plan.completed.contains($0.id)
                }.reduce(0) { $0 + $1.minutes }

                HStack(spacing: 8) {
                    Image(systemName: "chart.pie").font(.system(size: 16))
                        .foregroundStyle(palette.accent).accessibilityHidden(true)
                    Text("\(task.minutes) min session · \(remaining) min total left")
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                    if let adjustment = task.paceAdjustmentPercent {
                        Text("\(adjustment, format: .number.sign(strategy: .always()))% pace")
                            .foregroundStyle(palette.secondary)
                    }
                }
                .font(.system(size: captionSize, weight: .medium))
                .monospacedDigit()
                .padding(8)
                .background(palette.background, in: RoundedRectangle(cornerRadius: 12))

                TimelineView(.periodic(from: .now, by: 1)) { context in
                    focusControls(task, at: context.date)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .paceCard()
        }
    }

    private func focusControls(_ task: StudyTask, at date: Date) -> some View {
        let remaining = focus.remaining(for: task, at: date)
        let running = focus.isRunning(for: task, at: date)
        let action = running ? "Pause Focus" : (remaining ?? 0) > 0 ? "Resume Focus" : "Start \(task.minutes)m Focus"

        return VStack(spacing: 16) {
            if let remaining {
                HStack {
                    Label(remaining == 0 ? "Focus complete" : running ? "Focus active" : "Focus paused", systemImage: "timer")
                    Spacer()
                    Text(String(format: "%02d:%02d", remaining / 60, remaining % 60))
                        .monospacedDigit()
                        .accessibilityLabel("\(remaining / 60) minutes, \(remaining % 60) seconds")
                }
                .font(.system(size: labelSize, weight: .semibold))
                .foregroundStyle(palette.timer)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(palette.timerBackground, in: RoundedRectangle(cornerRadius: 12))
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    stepsButton(task).fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    focusButton(task, action: action, running: running).fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 8) {
                    stepsButton(task)
                    focusButton(task, action: action, running: running)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func stepsButton(_ task: StudyTask) -> some View {
        Button { onSelect(task) } label: {
            HStack(spacing: 6) {
                Text("View steps")
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .font(.system(size: labelSize, weight: .semibold))
            .foregroundStyle(palette.accent)
        }
        .controlSize(.large)
        .paceButton()
    }

    private func focusButton(_ task: StudyTask, action: String, running: Bool) -> some View {
        Button { focus.toggle(task) } label: {
            Label(action, systemImage: running ? "pause.fill" : "play.fill")
                .font(.system(size: labelSize, weight: .semibold))
        }
        .controlSize(.large)
        .paceButton(prominent: true)
    }

    private func scheduleCheck(_ conflict: ScheduleConflict) -> some View {
        let suggestion = conflict.suggestedSession
        return VStack(spacing: 8) {
            HStack {
                sectionLabel("Schedule check")
                Spacer()
                badge("\(conflict.shortageMinutes)m shortage", icon: "exclamationmark.triangle",
                      foreground: palette.warning, background: palette.warningBackground)
            }
            .padding(.horizontal, 4)

            Button { onBookBuffer(suggestion) } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(conflict.shortageMinutes) more minutes needed").font(.system(size: titleSize, weight: .semibold))
                            Text(conflict.reason)
                                .font(.system(size: captionSize)).foregroundStyle(palette.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "plus.circle").font(.system(size: 20))
                            .foregroundStyle(palette.accent).accessibilityHidden(true)
                    }
                    Text("Book \(suggestion.minutes) min on \(suggestion.startsAt.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().hour().minute())).")
                        .font(.system(size: bodySize)).foregroundStyle(palette.secondary)
                        .lineSpacing(3)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .paceCard()
                .contentShape(RoundedRectangle(cornerRadius: 24))
            }
            .accessibilityIdentifier("bookBuffer")
        }
    }

    private var upcomingSessions: some View {
        VStack(spacing: 8) {
            HStack {
                sectionLabel("Upcoming sessions")
                Spacer()
                Button(action: onWeek) {
                    Text("See Week")
                        .font(.system(size: captionSize, weight: .medium))
                        .foregroundStyle(palette.accent)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }.paceButton()
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(upcoming) { task in
                    if task.id != upcoming.first?.id {
                        Rectangle().fill(palette.border).frame(height: 1)
                    }
                    upcomingRow(task)
                }
            }
            .paceCard()
        }
    }

    private func upcomingRow(_ task: StudyTask) -> some View {
        Button { onSelect(task) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title).font(.system(size: titleSize, weight: .semibold))
                    Text("\(task.startsAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) \(task.time) · \(task.minutes) min · \(task.course)")
                        .font(.system(size: captionSize)).monospacedDigit()
                        .foregroundStyle(palette.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(palette.secondary)
                    .accessibilityHidden(true)
            }
            .padding(16)
            .contentShape(Rectangle())
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: labelSize, weight: .semibold))
            .foregroundStyle(palette.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func badge(_ title: String, icon: String, foreground: Color, background: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: captionSize, weight: .medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(background, in: Capsule())
    }
}

struct FocusView: View {
    private let task: StudyTask?
    private let title: String
    private let minutes: Int?
    @Environment(\.dismiss) private var dismiss
    @State private var elapsed = 0
    @State private var running = true
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    init(task: StudyTask) {
        self.task = task
        title = task.title
        minutes = task.minutes
    }

    init(step: InboxAssignment.Step) {
        task = nil
        title = step.title
        minutes = step.minutes
    }
    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            if let task { CourseIcon(task: task) }
            Text(title).font(.title2.bold()).multilineTextAlignment(.center)
            Text(running ? "Focusing" : "Paused").foregroundStyle(.secondary).font(.subheadline)
            Text(String(format: "%02d:%02d:%02d", elapsed / 3600, elapsed / 60 % 60, elapsed % 60))
                .font(.system(size: 55, weight: .semibold, design: .monospaced))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .contentTransition(.numericText())
                .accessibilityLabel("\(elapsed / 60) minutes, \(elapsed % 60) seconds")
            if let minutes { Text("\(minutes) min planned").foregroundStyle(.secondary) }
            Spacer()
            Button { running.toggle() } label: {
                Label(running ? "Pause" : "Resume", systemImage: running ? "pause.fill" : "play.fill").frame(maxWidth: .infinity)
            }.controlSize(.large).paceButton(prominent: true)
            Button("End session") { dismiss() }.controlSize(.large).paceButton()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .onReceive(timer) { _ in if running { elapsed += 1 } }
    }
}
