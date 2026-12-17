import SwiftUI

struct StudyTask: Identifiable {
    let id: Int
    let title: String
    let course: String
    let assignment: String
    let minutes: Int
    let time: String
    let due: String
    let color: Color
    let icon: String
    let steps: [String]

    static let samples = [
        StudyTask(id: 1, title: "Implement the starter code", course: "CS 3398", assignment: "Software Engineering · Lab 4", minutes: 50, time: "9:00 AM", due: "Tomorrow, 11:59 PM", color: .blue, icon: "chevron.left.forwardslash.chevron.right", steps: ["Read the assignment and starter code", "Implement the required changes", "Run tests and verify output"]),
        StudyTask(id: 2, title: "Review practice problems", course: "MATH 3376", assignment: "Applied Linear Algebra · Review", minutes: 45, time: "11:30 AM", due: "Friday, 5:00 PM", color: .purple, icon: "chart.bar", steps: ["Review lecture notes", "Solve the practice problems", "Check solutions"]),
        StudyTask(id: 3, title: "Outline discussion response", course: "ENGL 2310", assignment: "Literature · Discussion 6", minutes: 30, time: "2:00 PM", due: "Friday, 11:59 PM", color: .orange, icon: "book", steps: ["Read the assigned excerpt", "Outline the response", "Write and review the draft"])
    ]
}

extension View {
    func paceCard() -> some View {
        background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 24))
    }
}

struct CourseIcon: View {
    let task: StudyTask
    var body: some View {
        Image(systemName: task.icon)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(task.color)
            .frame(width: 44, height: 44)
            .background(task.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            .accessibilityHidden(true)
    }
}

struct WeekStrip: View {
    @Binding var day: Int
    var onChange: (() -> Void)? = nil
    static let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { index in
                Button {
                    day = index
                    onChange?()
                } label: {
                    VStack(spacing: 5) {
                        Text(Self.days[index]).font(.caption.weight(.medium))
                        Text("\(14 + index)").font(.title3.weight(.semibold))
                        Circle().fill((index == 2) ? (day == index ? Color.white : Color.blue) : Color.clear)
                            .frame(width: 5, height: 5)
                    }
                    .foregroundStyle(day == index ? Color.white : Color.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(day == index ? Color.blue : Color.clear, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(Self.days[index]), December \(14 + index)")
                .accessibilityAddTraits(index == day ? .isSelected : [])
            }
        }
        .padding(8)
        .paceCard()
    }
}

struct TodayView: View {
    @Binding var completed: Set<Int>
    @Binding var day: Int
    var onSelect: (StudyTask) -> Void
    var onFocus: (StudyTask) -> Void
    var onWeek: () -> Void
    private var next: StudyTask? { StudyTask.samples.first { !completed.contains($0.id) } }
    private var minutes: Int { StudyTask.samples.filter { completed.contains($0.id) }.reduce(0) { $0 + $1.minutes } }
    private var total: Int { StudyTask.samples.reduce(0) { $0 + $1.minutes } }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Wednesday, December 16").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            WeekStrip(day: $day, onChange: { if day != 2 { onWeek() } })
            VStack(alignment: .leading, spacing: 12) {
                Text("Up next").font(.title2.bold())
                if let next {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            CourseIcon(task: next)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(next.course).font(.subheadline.weight(.semibold))
                                Text(next.assignment).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Label("\(next.minutes) min", systemImage: "clock").font(.caption).foregroundStyle(.secondary)
                        }
                        Text(next.title).font(.title2.bold())
                        Label("Due \(next.due)", systemImage: "calendar")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button { onFocus(next) } label: {
                            Label("Start focus", systemImage: "play.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .foregroundStyle(.white)
                                .background(Color.blue, in: RoundedRectangle(cornerRadius: 15))
                        }
                        .buttonStyle(.plain)
                        Button { onSelect(next) } label: {
                            HStack {
                                Spacer()
                                Text("View assignment").font(.subheadline.weight(.semibold))
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                Spacer()
                            }.foregroundStyle(Color.accentColor).padding(.vertical, 8)
                        }.buttonStyle(.plain)
                    }.padding(20).paceCard()
                } else {
                    Label("All sessions complete", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(24).paceCard()
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Today's sessions").font(.title2.bold())
                    Spacer()
                    Button(action: onWeek) { Label("View week", systemImage: "chevron.right").font(.subheadline.weight(.medium)) }
                    .labelStyle(.titleOnly)
                }
                TaskGroup(tasks: StudyTask.samples, completed: $completed, onSelect: onSelect)
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("Daily progress").font(.title2.bold())
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text("\(minutes)").font(.system(size: 34, weight: .bold))
                                Text("/ \(total) min").font(.subheadline).foregroundStyle(.secondary)
                            }
                            Text("Planned study time completed").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        ZStack {
                            Circle().stroke(Color(uiColor: .systemFill), lineWidth: 6)
                            Circle().trim(from: 0, to: Double(minutes) / Double(total))
                                .stroke(Color.blue, style: StrokeStyle(lineWidth: 6, lineCap: .round)).rotationEffect(.degrees(-90))
                            Text("\(minutes * 100 / total)%").font(.caption.weight(.semibold))
                        }.frame(width: 58, height: 58)
                    }
                    ProgressView(value: Double(minutes), total: Double(total)).tint(.blue)
                    HStack {
                        Text("\(completed.count) of \(StudyTask.samples.count) sessions")
                        Spacer()
                        Text("\(total - minutes) min left")
                    }.font(.caption).foregroundStyle(.secondary)
                }.padding(20).paceCard()
            }
            VStack(alignment: .leading, spacing: 12) {
                Text("Plan status").font(.title2.bold())
                VStack(spacing: 0) {
                    status("No scheduling conflicts", subtitle: "In this sample plan", icon: "checkmark.circle", color: .green)
                    Divider().padding(.leading, 64)
                    status("Canvas not connected", subtitle: "Showing sample assignments", icon: "arrow.clockwise", color: .blue)
                }.paceCard()
            }
        }
    }

    private func status(_ title: String, subtitle: String, icon: String, color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(color)
                .frame(width: 38, height: 38).background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }.padding(16)
    }
}

struct TaskGroup: View {
    let tasks: [StudyTask]
    @Binding var completed: Set<Int>
    let onSelect: (StudyTask) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if tasks.isEmpty {
                Text("Nothing scheduled here.").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(24)
            }
            ForEach(tasks) { task in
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
                            CourseIcon(task: task)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(task.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                Text("\(task.course) · \(task.minutes) min").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 2)
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(task.time).font(.caption2).foregroundStyle(.secondary)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                }.padding(.vertical, 12).padding(.horizontal, 12)
                if task.id != tasks.last?.id { Divider().padding(.leading, 66) }
            }
        }.paceCard()
    }
}

struct AssignmentDetail: View {
    let task: StudyTask
    let onFocus: () -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    CourseIcon(task: task)
                    Text(task.course).font(.subheadline).foregroundStyle(.secondary)
                    Text(task.title).font(.largeTitle.bold())
                    Text(task.assignment).foregroundStyle(.secondary)
                    Label("Due \(task.due) · \(task.minutes) min", systemImage: "calendar").font(.subheadline)
                    Text("Action plan").font(.title2.bold()).padding(.top, 8)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(task.steps.enumerated()), id: \.offset) { index, step in
                            HStack(alignment: .top) {
                                Text("\(index + 1)").font(.caption.weight(.semibold)).foregroundStyle(.blue)
                                    .frame(width: 26, height: 26).background(Color.blue.opacity(0.12), in: Circle())
                                Text(step).frame(maxWidth: .infinity, alignment: .leading)
                            }.padding(16)
                            if index < task.steps.count - 1 { Divider().padding(.leading, 52) }
                        }
                    }.paceCard()
                    Button(action: onFocus) {
                        Label("Start focus", systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity).padding(10)
                    }.buttonStyle(.borderedProminent)
                }.padding(20)
            }.background(Color(uiColor: .systemGroupedBackground))
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
    }
}

struct FocusView: View {
    let task: StudyTask
    @Environment(\.dismiss) private var dismiss
    @State private var elapsed = 0
    @State private var running = true
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            CourseIcon(task: task)
            Text(task.title).font(.title2.bold()).multilineTextAlignment(.center)
            Text(running ? "Focusing" : "Paused").foregroundStyle(.secondary).font(.subheadline)
            Text(String(format: "%02d:%02d:%02d", elapsed / 3600, elapsed / 60 % 60, elapsed % 60))
                .font(.system(size: 55, weight: .semibold, design: .monospaced))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .contentTransition(.numericText())
                .accessibilityLabel("\(elapsed / 60) minutes, \(elapsed % 60) seconds")
            Text("\(task.minutes) min planned").foregroundStyle(.secondary)
            Spacer()
            Button { running.toggle() } label: {
                Label(running ? "Pause" : "Resume", systemImage: running ? "pause.fill" : "play.fill").frame(maxWidth: .infinity).padding(12)
            }.buttonStyle(.borderedProminent)
            Button("End session") { dismiss() }.font(.headline).padding(12)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .onReceive(timer) { _ in if running { elapsed += 1 } }
    }
}
