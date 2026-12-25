import SwiftUI

struct StudyTask: Identifiable, Codable {
    let id: String
    let assignmentID: String
    var title: String
    var course: String
    var assignment: String
    var minutes: Int
    var startsAt: Date
    var dueAt: Date?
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

    func time(in calendar: Calendar) -> String {
        let end = startsAt.addingTimeInterval(Double(max(0, minutes)) * 60)
        return Date.IntervalFormatStyle(date: .omitted, time: .shortened, timeZone: calendar.timeZone).format(startsAt..<end)
    }
}

struct ScheduleConflict: Codable {
    let shortageMinutes: Int
    let reason: String
    let suggestedSession: StudyTask
}

struct BusyEvent: Identifiable, Codable {
    let id: String
    let title: String
    let interval: DateInterval
}

struct DailyHours: Codable {
    var start: Int
    var end: Int

    func contains(_ hour: Int) -> Bool {
        if start == end { return true }
        if start < end { return (start..<end).contains(hour) }
        return hour >= start || hour < end
    }
}

struct PlanningPreferences: Codable {
    var timeZoneID: String?
    var studyHours: DailyHours?
    var quietHours: DailyHours?
    var breakMinutes: Int?

    var sessionMinutes = 30
    var dailyLimit = 180
    var bufferMinutes = 120

    var timeZone: TimeZone { timeZoneID.flatMap(TimeZone.init(identifier:)) ?? .autoupdatingCurrent }
    var calendar: Calendar {
        var calendar = Calendar.autoupdatingCurrent
        calendar.timeZone = timeZone
        return calendar
    }
}

struct StudyPlan: Codable {
    var studyReminders: Bool?
    var activeFocus: ActiveFocus?
    var setupComplete: Bool?
    var profile: LocalProfile?

    var preferences: PlanningPreferences?
    var recordedEffort: [FocusEffort] = []
    var assignmentEdits: [String: AssignmentEdits] = [:]
    var busyEvents: [BusyEvent] = []
    var assignments: [InboxAssignment] = []
    var sessions: [StudyTask] = []
    var completed: Set<StudyTask.ID> = []
    var conflict: ScheduleConflict?
    var lastSync: Date?
    var canvasConnection: CanvasConnection?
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

struct TodayView: View {
    let plan: StudyPlan
    let today: Date
    let activeFocus: ActiveFocus?
    let onFocus: (StudyTask) -> Void
    let onSelect: (StudyTask) -> Void
    let onInbox: () -> Void
    let onToggleSession: (StudyTask.ID) -> Void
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
    private var tasks: [StudyTask] { plan.activeSessions.sorted { $0.startsAt < $1.startsAt } }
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
            if !todaysTasks.isEmpty { agenda }
            if let conflict = plan.conflict {
                scheduleCheck(conflict)
            }
            if !upcoming.isEmpty {
                upcomingSessions
            }
        }
        .buttonStyle(.plain)
    }

    private var agenda: some View {
        let planned = todaysTasks.reduce(0) { $0 + $1.minutes }
        let finished = todaysTasks.filter { plan.completed.contains($0.id) }.reduce(0) { $0 + $1.minutes }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionLabel("Today’s sessions")
                Spacer()
                Button("View week", action: onWeek).paceButton()
            }
            ProgressView(value: Double(finished), total: Double(max(1, planned))) {
                Text("\(finished) of \(planned) planned minutes complete")
                    .font(.footnote).foregroundStyle(palette.secondary)
            }
            ForEach(todaysTasks) { task in
                let complete = plan.completed.contains(task.id)
                HStack(spacing: 8) {
                    Button { onToggleSession(task.id) } label: {
                        Image(systemName: complete ? "checkmark.circle.fill" : "circle")
                            .font(.title3).foregroundStyle(palette.accent)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(complete ? "Reopen \(task.title)" : "Complete \(task.title)")
                    Button { onSelect(task) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(task.title).font(.subheadline.weight(.semibold))
                            StudyOverview(guide: plan.guide(for: task))
                            Text("\(task.time(in: calendar)) · \(task.course) · \(task.minutes) min")
                                .font(.footnote).foregroundStyle(palette.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(16)
        .paceCard()
    }

    private var emptyToday: some View {
        let finished = !todaysTasks.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            Label(finished ? "All sessions complete" : "No sessions today",
                  systemImage: finished ? "checkmark.circle" : "calendar")
                .foregroundStyle(palette.accent)
                .font(.system(size: titleSize, weight: .semibold))
            if !finished {
                Text("Open an assignment in Inbox to schedule study time.")
                    .font(.system(size: bodySize))
                    .foregroundStyle(palette.secondary)
            }
            Button("Open Inbox", action: onInbox).paceButton(prominent: true)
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
            let date = today.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().inTimeZone(calendar.timeZone))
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
                Text(task.time(in: calendar)).font(.system(size: labelSize, design: .monospaced))
                    .foregroundStyle(palette.secondary)
            }
            .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(task.assignment == task.title ? task.course : "\(task.course) · \(task.assignment)").fontWeight(.semibold)
                            .foregroundStyle(palette.accent)
                        if let due = task.dueAt {
                            Text("Due \(due.formatted(.dateTime.weekday(.abbreviated).hour().minute().inTimeZone(calendar.timeZone)))")
                                .foregroundStyle(palette.secondary)
                        }
                    }.font(.system(size: captionSize))
                    Text(task.title).font(.system(size: titleSize, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    StudyOverview(guide: plan.guide(for: task))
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

                if let activeFocus, activeFocus.target.sessionID == task.id,
                   let plannedSeconds = activeFocus.target.plannedSeconds {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        let remaining = max(0, plannedSeconds - activeFocus.elapsedSeconds())
                        HStack {
                            Label(activeFocus.isRunning ? "Focus active" : "Focus paused", systemImage: "timer")
                            Spacer()
                            Text(Duration.seconds(remaining), format: .time(pattern: .minuteSecond))
                                .monospacedDigit()
                        }
                        .font(.system(size: labelSize, weight: .semibold))
                        .foregroundStyle(palette.timer)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(palette.timerBackground, in: RoundedRectangle(cornerRadius: 12))
                    }
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        stepsButton(task).fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        focusButton(task).fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        stepsButton(task)
                        focusButton(task)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .paceCard()
        }
    }

    private func stepsButton(_ task: StudyTask) -> some View {
        Button { onSelect(task) } label: {
            HStack(spacing: 6) {
                Text("View details")
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .accessibilityHidden(true)
            }
            .font(.system(size: labelSize, weight: .semibold))
            .foregroundStyle(palette.accent)
        }
        .controlSize(.large)
        .paceButton()
    }

    private func focusButton(_ task: StudyTask) -> some View {
        Button { onFocus(task) } label: {
            Label(activeFocus == nil ? "Start \(task.minutes)m Focus" : "Return to Focus",
                  systemImage: activeFocus == nil ? "play.fill" : "timer")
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
                    Text("\(task.startsAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().inTimeZone(calendar.timeZone))) \(task.time(in: calendar)) · \(task.minutes) min · \(task.course)")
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

extension Date.FormatStyle {
    func inTimeZone(_ zone: TimeZone) -> Self {
        var style = self
        style.timeZone = zone
        return style
    }
}
