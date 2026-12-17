import SwiftUI

private struct WeekStrip: View {
    @Binding var day: Date
    let tasks: [StudyTask]
    let days: [Date]
    let calendar: Calendar

    var body: some View {
        HStack(spacing: 4) {
            ForEach(days, id: \.self) { date in
                let selected = calendar.isDate(date, inSameDayAs: day)
                let hasSessions = tasks.contains { calendar.isDate($0.startsAt, inSameDayAs: date) }
                Button {
                    day = date
                } label: {
                    VStack(spacing: 5) {
                        Text(date, format: .dateTime.weekday(.narrow)).font(.caption.weight(.medium))
                        Text(date, format: .dateTime.day()).font(.title3.weight(.semibold))
                        Circle().fill(hasSessions ? (selected ? Color.white : Color.blue) : Color.clear)
                            .frame(width: 5, height: 5)
                    }
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(selected ? Color.blue : Color.clear, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(date, format: .dateTime.weekday(.wide).month(.wide).day()))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(8)
        .paceCard()
    }
}

private struct TaskGroup: View {
    let tasks: [StudyTask]
    let events: [BusyEvent]
    @Binding var completed: Set<StudyTask.ID>
    let onSelect: (StudyTask) -> Void

    enum Entry: Identifiable {
        case study(StudyTask), busy(BusyEvent)
        var id: String {
            switch self {
            case .study(let task): "study-" + task.id
            case .busy(let event): "busy-" + event.id
            }
        }
        var start: Date {
            switch self {
            case .study(let task): task.startsAt
            case .busy(let event): event.interval.start
            }
        }
    }

    private var entries: [Entry] {
        (tasks.map(Entry.study) + events.map(Entry.busy)).sorted { $0.start < $1.start }
    }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(entries) { entry in
                switch entry {
                case .busy(let event):
                    VStack(alignment: .leading, spacing: 5) {
                        Label("Busy · Outlook Calendar", systemImage: "lock.fill").font(.caption.bold())
                        Text(event.title).font(.headline)
                        Text(event.interval.start.formatted(date: .omitted, time: .shortened) + " – " +
                             event.interval.end.formatted(date: .omitted, time: .shortened) + " · Read-only").font(.caption)
                    }
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                    .padding().background(.quaternary.opacity(0.4))
                case .study(let task):
                    HStack(spacing: 10) {
                        Button {
                            if completed.contains(task.id) { completed.remove(task.id) } else { completed.insert(task.id) }
                        } label: {
                            Image(systemName: completed.contains(task.id) ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 24))
                                .foregroundStyle(completed.contains(task.id) ? Color.blue : Color.secondary)
                                .frame(width: 44, height: 44)
                        }.buttonStyle(.plain)
                        .accessibilityLabel(completed.contains(task.id) ? "Reopen \(task.title)" : "Complete \(task.title)")
                        Button { onSelect(task) } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 4) {
                                    let draft = task.publicationStatus == .proposed
                                    Label((task.publicationStatus?.rawValue ?? "Scheduled") + (task.isPinned == true ? " · Pinned" : draft ? " · Draft" : ""),
                                          systemImage: task.isPinned == true ? "pin.fill" : draft ? "sparkles" : "checkmark.circle.fill")
                                        .font(.caption.bold()).foregroundStyle(draft ? Color.indigo : Color.green)
                                    Text(task.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                    Text("\(task.time) · \(task.course) · \(task.minutes) min").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 2)
                                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                    }.padding(.vertical, 12).padding(.horizontal, 12)
                }
                if entry.id != entries.last?.id { Divider().padding(.leading, 66) }
            }
        }.paceCard()
    }
}

struct WeekView: View {
    @Binding var day: Date
    @Binding var plan: StudyPlan
    @Binding var manual: [InboxAssignment]
    let onSelect: (StudyTask) -> Void
    let onAssignment: (String) -> Void
    @Environment(\.calendar) private var systemCalendar
    @State private var singleDay = false
    @State private var reviewing = false
    @State private var target: InboxAssignment?
    @State private var targetDate = Date.now

    private var calendar: Calendar {
        var value = systemCalendar
        value.firstWeekday = 2
        return value
    }

    var body: some View {
        if let week = calendar.dateInterval(of: .weekOfYear, for: day) {
            let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: week.start) }
            let tasks = plan.sessions.filter { week.start <= $0.startsAt && $0.startsAt < week.end }
            let events = plan.busyEvents.filter { $0.interval.start < week.end && $0.interval.end > week.start }
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text(week.start.formatted(.dateTime.month().day()) + " – " +
                         (days.last ?? day).formatted(.dateTime.month().day())).font(.headline)
                    Spacer()
                    Button("Today") { day = .now; singleDay = false }.paceButton()
                    arrow(-1)
                    arrow(1)
                }
                WeekStrip(day: Binding(get: { day }, set: { day = $0; singleDay = true }),
                          tasks: tasks, days: days, calendar: calendar)
                if let conflict = plan.conflict, week.start <= conflict.suggestedSession.startsAt,
                   conflict.suggestedSession.startsAt < week.end {
                    HStack {
                        VStack(alignment: .leading, spacing: 5) {
                            Label("Unscheduled: \(conflict.shortageMinutes) min", systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline.bold()).foregroundStyle(.orange)
                            Text(conflict.suggestedSession.course + " · " + conflict.reason).font(.caption)
                        }
                        Spacer()
                        Button("Review plan") { reviewing = true }.paceButton()
                    }.padding().paceCard()
                }
                HStack {
                    if singleDay {
                        Button("Show all week") { singleDay = false }.paceButton()
                    } else {
                        Text("All week to-dos (\(tasks.count + events.count))").font(.headline)
                    }
                    Spacer()
                    Text("\(tasks.reduce(0) { $0 + $1.minutes }) min study").font(.caption).foregroundStyle(.secondary)
                }
                if tasks.isEmpty && events.isEmpty && !singleDay {
                    ContentUnavailableView("Nothing scheduled this week", systemImage: "calendar")
                }
                ForEach(days, id: \.self) { date in
                    if !singleDay || calendar.isDate(date, inSameDayAs: day) {
                        section(date, tasks, events)
                    }
                }
                unscheduled(week)
                Text("Busy · Outlook   Proposed · Draft   Published · Calendar   Pinned · Fixed time")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .confirmationDialog("Review plan", isPresented: $reviewing, presenting: plan.conflict) { conflict in
                Button("Place session") {
                    let task = conflict.suggestedSession
                    if !plan.sessions.contains(where: { $0.id == task.id }) {
                        plan.sessions.append(task)
                        if let index = plan.assignments.firstIndex(where: { $0.id == task.assignmentID }),
                           let minutes = plan.assignments[index].unscheduledMinutes {
                            plan.assignments[index].unscheduledMinutes = max(0, minutes - task.minutes)
                        }
                    }
                    day = task.startsAt
                    plan.conflict = nil
                }
            } message: { conflict in
                let task = conflict.suggestedSession
                Text("\(task.title) · \(task.startsAt.formatted(date: .abbreviated, time: .omitted)) · \(task.time)")
            }
            .sheet(item: $target) { item in
                NavigationStack {
                    Form { DatePicker("Target date", selection: $targetDate) }
                        .navigationTitle(item.title)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { target = nil } }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Save") {
                                    if let index = manual.firstIndex(where: { $0.id == item.id }) {
                                        manual[index].dueAt = targetDate
                                    } else if let index = plan.assignments.firstIndex(where: { $0.id == item.id }) {
                                        plan.assignments[index].dueAt = targetDate
                                    }
                                    day = targetDate
                                    target = nil
                                }
                            }
                        }
                }.presentationDetents([.medium, .large])
            }
        }
    }

    private func arrow(_ offset: Int) -> some View {
        Button {
            day = calendar.date(byAdding: .weekOfYear, value: offset, to: day) ?? day
            singleDay = false
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
        }.buttonBorderShape(.circle).paceButton().accessibilityLabel(offset < 0 ? "Previous week" : "Next week")
    }

    @ViewBuilder private func section(_ date: Date, _ tasks: [StudyTask], _ events: [BusyEvent]) -> some View {
        let sessions = tasks.filter { calendar.isDate($0.startsAt, inSameDayAs: date) }
        let busy = events.filter { calendar.isDate($0.interval.start, inSameDayAs: date) || $0.interval.contains(date) && $0.interval.end > date }
        if singleDay || !sessions.isEmpty || !busy.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(date.formatted(.dateTime.weekday(.wide).month().day()) + (calendar.isDateInToday(date) ? " · Today" : ""))
                        .font(.subheadline.bold())
                    Spacer()
                    Text("\(sessions.reduce(0) { $0 + $1.minutes }) min").font(.caption).foregroundStyle(.secondary)
                }
                if sessions.isEmpty && busy.isEmpty {
                    Text("Nothing scheduled this day.").foregroundStyle(.secondary)
                } else {
                    TaskGroup(tasks: sessions, events: busy, completed: $plan.completed, onSelect: onSelect)
                }
            }
        }
    }

    @ViewBuilder private func unscheduled(_ week: DateInterval) -> some View {
        let scheduled = Set(plan.sessions.map(\.assignmentID))
        let items = (plan.assignments + manual).filter { item in
            !item.isCompleted && (!scheduled.contains(item.id) || (item.unscheduledMinutes ?? 0) > 0)
                && (item.dueAt.map { week.start <= $0 && $0 < week.end } ?? true)
        }
        if !items.isEmpty {
            Text("Unscheduled to-dos (\(items.count))").font(.headline)
            VStack(spacing: 0) {
                ForEach(items) { item in
                    HStack {
                        Button { onAssignment(item.id) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.title).font(.subheadline.bold())
                                Text(item.course + " · " + (item.dueAt?.formatted(date: .abbreviated, time: .shortened) ?? "Undated"))
                                    .font(.caption).foregroundStyle(.secondary)
                                if let minutes = item.unscheduledMinutes, minutes > 0 {
                                    Text("\(minutes) min short").font(.caption).foregroundStyle(.orange)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                        if item.dueAt == nil {
                            Button("Target") { targetDate = max(day, .now); target = item }
                        } else if plan.conflict?.suggestedSession.assignmentID == item.id {
                            Button("Place") { reviewing = true }
                        } else {
                            Button("Review") { onAssignment(item.id) }
                        }
                    }.paceButton().padding()
                    if item.id != items.last?.id { Divider() }
                }
            }.paceCard()
        }
    }
}
