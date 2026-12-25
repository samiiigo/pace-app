import SwiftUI

struct FocusTarget: Codable {
    let assignmentID: InboxAssignment.ID
    let title: String
    let course: String
    let assignment: String
    let plannedMinutes: Int?
    var sessionID: StudyTask.ID?
    var stepID: InboxAssignment.Step.ID?

    var plannedSeconds: Int? { plannedMinutes.map { min($0, Int.max / 60) * 60 } }

    init(assignment item: InboxAssignment, minutes: Int?) {
        assignmentID = item.id
        title = item.title
        course = item.course
        assignment = item.title
        plannedMinutes = minutes.flatMap { $0 > 0 ? $0 : nil }
    }

    init(task: StudyTask) {
        assignmentID = task.assignmentID
        title = task.title
        course = task.course
        assignment = task.assignment
        plannedMinutes = task.minutes > 0 ? task.minutes : nil
        sessionID = task.id
    }

    init(step: InboxAssignment.Step, assignment item: InboxAssignment) {
        assignmentID = item.id
        title = step.title
        course = item.course
        assignment = item.title
        plannedMinutes = step.minutes.flatMap { $0 > 0 ? $0 : nil }
        stepID = step.id
    }
}

struct ActiveFocus: Codable {
    let target: FocusTarget
    private var accumulated: TimeInterval = 0
    private var resumedAt: Date?

    init(target: FocusTarget, now: Date = .now) {
        self.target = target
        resumedAt = now
    }

    var isRunning: Bool { resumedAt != nil }

    func elapsedSeconds(at now: Date = .now) -> Int {
        let elapsed = accumulated + runningDuration(at: now)
        return elapsed >= Double(Int.max) ? Int.max : Int(elapsed)
    }

    mutating func pause(at now: Date = .now) {
        accumulated += runningDuration(at: now)
        resumedAt = nil
    }

    mutating func toggle(at now: Date = .now) {
        if isRunning { pause(at: now) }
        else { resumedAt = now }
    }

    private func runningDuration(at now: Date) -> TimeInterval {
        resumedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0
    }
}

struct FocusEffort: Identifiable, Codable {
    var id = UUID()
    let assignmentID: InboxAssignment.ID
    let sessionID: StudyTask.ID?
    let stepID: InboxAssignment.Step.ID?
    let title: String
    let loggedAt: Date
    let minutes: Int
    let plannedMinutes: Int?
    let measuredSeconds: Int?
}

struct FocusView: View {
    var guide: StudyGuide? = nil
    @Binding var focus: ActiveFocus?
    let onSave: (Int, Int?) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @ScaledMetric(relativeTo: .largeTitle) private var clockSize = 48.0
    @State private var measuredSeconds: Int?
    @State private var effortInput = ""
    @State private var manualInput = ""
    @State private var showingManualEntry = false
    @State private var wasRunning = false

    private var palette: TodayPalette { TodayPalette(scheme: scheme) }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                if let focus {
                    VStack(spacing: 24) {
                        header
                        if measuredSeconds == nil { Spacer(minLength: 0) }
                        taskContext(focus.target)
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            timerCard(focus)
                        }
                        if let measuredSeconds {
                            confirmation(measuredSeconds, plannedMinutes: focus.target.plannedMinutes)
                        }
                        Spacer(minLength: 0)
                        controls(focus)
                    }
                    .padding(20)
                    .frame(maxWidth: 620)
                    .frame(minHeight: geometry.size.height)
                    .frame(maxWidth: .infinity)
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(palette.background)
        .sheet(isPresented: $showingManualEntry) { manualEntry }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Button("Close", systemImage: "xmark") { dismiss() }
                .frame(minHeight: 44)
            Spacer(minLength: 0)
            Text("Focus").font(.headline).foregroundStyle(.primary).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button("Log time") {
                manualInput = measuredSeconds == nil ? "" : effortInput
                showingManualEntry = true
            }.frame(minHeight: 44)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(palette.accent)
    }

    private func taskContext(_ target: FocusTarget) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "book")
                .font(.title2)
                .foregroundStyle(palette.accent)
                .frame(width: 56, height: 56)
                .background(palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 20))
                .accessibilityHidden(true)
            Text("\(target.course) · \(target.assignment)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.accent)
            Text(target.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if let guide { StudyOverview(guide: guide) }
        }
        .multilineTextAlignment(.center)
    }

    private func timerCard(_ focus: ActiveFocus) -> some View {
        let elapsed = focus.elapsedSeconds()
        let running = focus.isRunning
        return VStack(spacing: 8) {
            Label(running ? "Focusing" : "Paused", systemImage: running ? "circle.fill" : "pause.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(running ? palette.timer : palette.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(running ? palette.timerBackground : palette.border, in: Capsule())

            Text(Self.clock(elapsed, hours: true))
                .font(.system(size: clockSize, weight: .semibold, design: .monospaced))
                .minimumScaleFactor(0.4).lineLimit(1)
                .accessibilityLabel("Elapsed time")
                .accessibilityValue("\(elapsed / 60) minutes, \(elapsed % 60) seconds")
                .accessibilityIdentifier("focusElapsed")

            if let minutes = focus.target.plannedMinutes, let plannedSeconds = focus.target.plannedSeconds {
                let remaining = max(0, plannedSeconds - elapsed)
                Text("\(minutes) min planned · \(Self.clock(remaining, hours: remaining >= 3600)) remaining")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(palette.secondary)
                ProgressView(value: min(Double(elapsed) / Double(plannedSeconds), 1))
                    .tint(palette.accent)
                    .accessibilityLabel("Planned time used")
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity)
        .paceCard()
    }

    private func confirmation(_ seconds: Int, plannedMinutes: Int?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Confirm actual effort").font(.headline).accessibilityAddTraits(.isHeader)
            if let plannedMinutes {
                Text("Measured \(Self.clock(seconds, hours: seconds >= 3600)) against \(plannedMinutes) min planned.")
                    .foregroundStyle(palette.secondary)
            } else {
                Text("Measured \(Self.clock(seconds, hours: seconds >= 3600)).")
                    .foregroundStyle(palette.secondary)
            }
            TextField("Actual minutes", text: $effortInput)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Actual minutes")
            Button("Confirm effort") {
                if let minutes = Self.validMinutes(effortInput) { onSave(minutes, seconds) }
            }
            .disabled(Self.validMinutes(effortInput) == nil)
            .controlSize(.large)
            .paceButton(prominent: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .paceCard()
    }

    private func controls(_ active: ActiveFocus) -> some View {
        let layout = dynamicType.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        return VStack(spacing: 8) {
            if measuredSeconds != nil {
                Button("Cancel confirmation") {
                    measuredSeconds = nil
                    if wasRunning { focus?.toggle() }
                }.controlSize(.large).paceButton()
            } else {
                layout {
                    Button {
                        focus?.toggle()
                    } label: {
                        Label(active.isRunning ? "Pause" : "Resume", systemImage: active.isRunning ? "pause.fill" : "play.fill")
                            .frame(maxWidth: .infinity)
                    }.paceButton(prominent: true)
                    Button(role: .destructive) {
                        wasRunning = active.isRunning
                        focus?.pause()
                        let elapsed = focus?.elapsedSeconds() ?? 0
                        measuredSeconds = elapsed
                        effortInput = String(max(1, elapsed / 60 + (elapsed % 60 >= 30 ? 1 : 0)))
                    } label: {
                        Text("End session").frame(maxWidth: .infinity)
                    }.paceButton()
                }.controlSize(.large)
            }
            Text("Ending a timer never marks Canvas coursework submitted.")
                .font(.caption).foregroundStyle(palette.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var manualEntry: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Minutes", text: $manualInput).keyboardType(.numberPad)
                } footer: {
                    Text("Enter the total time spent on this session.")
                }
            }
            .navigationTitle("Log time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingManualEntry = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let minutes = Self.validMinutes(manualInput) else { return }
                        showingManualEntry = false
                        onSave(minutes, nil)
                    }.disabled(Self.validMinutes(manualInput) == nil)
                }
            }
        }
    }

    private static func validMinutes(_ input: String) -> Int? {
        guard let minutes = Int(input.trimmingCharacters(in: .whitespacesAndNewlines)), minutes > 0 else { return nil }
        return minutes
    }

    private static func clock(_ seconds: Int, hours: Bool) -> String {
        let minutes = (hours ? seconds / 60 % 60 : seconds / 60)
        let remainder = seconds % 60
        if hours { return String(format: "%02lld:%02lld:%02lld", Int64(seconds / 3600), Int64(minutes), Int64(remainder)) }
        return String(format: "%02lld:%02lld", Int64(minutes), Int64(remainder))
    }
}
