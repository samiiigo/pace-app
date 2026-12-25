import SwiftUI

struct AssignmentEdits: Codable {
    var notes: String?
    var guide: StudyGuide?
    var guideTitle: String?
    var guideInstructions: String?
    var estimateMinutes: Int?
    var steps: [InboxAssignment.Step]?
    var stepCompletion: [InboxAssignment.Step.ID: Bool] = [:]
}

struct AssignmentDetail: View {
    let assignment: InboxAssignment
    @Binding var plan: StudyPlan
    let sessions: [StudyTask]
    @Binding var edits: AssignmentEdits
    let onStepFocus: (InboxAssignment.Step) -> Void
    let onSessionFocus: () -> Void
    let onResumeFocus: (() -> Void)?
    let onToggleCompletion: (() -> Void)?
    let onReviewPlan: () -> Void

    @Environment(\.calendar) private var calendar
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var showingSuggestion = false
    @State private var editingAssignment = false
    @State private var sessionDraft: StudyTask?
    @State private var editor: Editor?
    @State private var estimateInput = ""
    @State private var stepDraft: [InboxAssignment.Step] = []

    private enum Editor: String, Identifiable {
        case estimate, steps, explanation, instructions
        var id: Self { self }
    }

    private var palette: TodayPalette { TodayPalette(scheme: scheme) }
    private var steps: [InboxAssignment.Step] { edits.steps ?? assignment.detailSteps }
    private var nextStep: InboxAssignment.Step? { steps.first { !isComplete($0) } }

    private var canvasURL: URL? {
        guard let url = assignment.canvasURL,
              url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private var estimateText: String {
        if let minutes = edits.estimateMinutes { return "\(minutes) min" }
        if let estimate = assignment.estimate {
            if let upper = estimate.maximumMinutes, upper > estimate.minimumMinutes {
                return "\(estimate.minimumMinutes)–\(upper) min"
            }
            return "\(estimate.minimumMinutes) min"
        }
        if let minutes = assignment.estimatedMinutes { return "\(minutes) min" }
        return "No estimate yet"
    }

    private var scheduledPercent: Int? {
        guard let total = edits.estimateMinutes ?? assignment.estimatedTotal, total > 0 else { return nil }
        let minutes: Double
        if edits.estimateMinutes == nil, let unscheduled = assignment.unscheduledMinutes {
            minutes = Double(total) - Double(unscheduled)
        } else {
            minutes = sessions.filter { $0.publicationStatus != .proposed }
                .reduce(0) { $0 + Double(max(0, $1.minutes)) }
        }
        return Int((min(1, max(0, minutes / Double(total))) * 100).rounded())
    }

    private var estimateExplanation: String {
        let estimate = assignment.estimate
        return [
            estimate?.baselineMinutes.map { "Baseline \($0) min" },
            estimate?.explanation,
            estimate?.confidence.map { "\($0) confidence" }
        ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                StudyCard(item: assignment, edits: $edits) { showingSuggestion = true }
                effort
                actionPlan
                if let deliverables = assignment.deliverables, !deliverables.isEmpty {
                    section("Required deliverables") {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(deliverables) { deliverable in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(deliverable.title)
                                    Spacer()
                                    if let evidence = deliverable.evidence {
                                        Text(evidence).font(.caption).foregroundStyle(palette.secondary)
                                    }
                                }
                            }
                        }.padding(16)
                    }
                }
                if !assignment.isCompleted {
                    Button("Schedule session", systemImage: "calendar.badge.plus") {
                        sessionDraft = StudyTask(
                            id: "local-" + UUID().uuidString, assignmentID: assignment.id,
                            title: assignment.title, course: assignment.course, assignment: assignment.title,
                            minutes: min(480, max(1, edits.estimateMinutes ?? assignment.estimatedTotal ?? (plan.preferences ?? PlanningPreferences()).sessionMinutes)),
                            startsAt: Date.now.addingTimeInterval(300), dueAt: assignment.dueAt,
                            steps: steps.map(\.title), paceAdjustmentPercent: nil, publicationStatus: nil
                        )
                    }.controlSize(.large).paceButton(prominent: sessions.isEmpty)
                }
                if !sessions.isEmpty { scheduledSessions }
            }
            .padding(20)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(palette.background)
        .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if assignment.canvasURL == nil && onToggleCompletion != nil {
                        Button("Edit assignment") { editingAssignment = true }
                    }
                    if let instructions = assignment.instructions, !instructions.isEmpty {
                        Button("Assignment instructions") { editor = .instructions }
                    }
                    if let onToggleCompletion {
                        Button(assignment.isCompleted ? "Reopen assignment" : "Mark complete in Pace",
                               action: onToggleCompletion)
                    }
                    Button("Review plan", action: onReviewPlan)
                } label: {
                    Image(systemName: "ellipsis")
                }.accessibilityLabel("Assignment options")
            }
        }
        .sheet(isPresented: $editingAssignment) {
            AddInboxAssignment(original: assignment) { item in
                plan.upsert(item)
            }
        }
        .sheet(item: $sessionDraft) { draft in
            SessionEditor(plan: $plan, draft: draft)
        }
        .sheet(item: $editor, content: editorSheet)
        .sheet(isPresented: $showingSuggestion) {
            PlanPreview(assignment: assignment, notes: edits.notes, replacing: !steps.isEmpty) { suggestion, replacePlan in
                var updated = edits
                if replacePlan {
                    updated.steps = suggestion.steps.map {
                        InboxAssignment.Step(id: UUID().uuidString, title: $0.title, minutes: $0.minutes)
                    }
                    updated.stepCompletion = [:]
                    updated.estimateMinutes = suggestion.total
                }
                updated.guide = suggestion.guide
                updated.guideTitle = assignment.title
                updated.guideInstructions = assignment.instructions
                edits = updated
                showingSuggestion = false
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(assignment.course).font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)
            Text(assignment.title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("assignmentTitle")
            if let due = assignment.dueAt {
                Text("Due \(due.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute().inTimeZone(calendar.timeZone)))")
                    .monospacedDigit().foregroundStyle(palette.secondary)
            } else {
                Text("No due date").foregroundStyle(palette.secondary)
            }
            if let reason = assignment.reviewReason {
                Label(reason, systemImage: "exclamationmark.circle").foregroundStyle(palette.warning)
            }

            if canvasURL != nil || assignment.canvasSubmissionStatus != nil {
                let layout = dynamicType.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                layout {
                    if let canvasURL {
                        Link(destination: canvasURL) {
                            Label("Open in Canvas", systemImage: "arrow.up.right.square")
                        }.paceButton()
                    }
                    if !dynamicType.isAccessibilitySize && canvasURL != nil { Spacer() }
                    if let status = assignment.canvasSubmissionStatus {
                        Text("Canvas: \(status)").foregroundStyle(palette.secondary)
                    }
                }.font(.caption.weight(.medium))
            }
        }
    }

    private var effort: some View {
        section("Estimated effort") {
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack { estimateValue; Spacer(minLength: 8); coverage }
                    VStack(alignment: .leading, spacing: 4) { estimateValue; coverage }
                }
                if edits.estimateMinutes != nil {
                    Text("Edited in Pace").font(.caption).foregroundStyle(palette.secondary)
                }
                if !estimateExplanation.isEmpty {
                    Text(estimateExplanation).font(.caption).foregroundStyle(palette.secondary)
                }
                let layout = dynamicType.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 16))
                layout {
                    Button("Edit estimate") {
                        estimateInput = (edits.estimateMinutes ?? assignment.estimatedTotal).map(String.init) ?? ""
                        editor = .estimate
                    }
                    if !estimateExplanation.isEmpty {
                        Button("Why this estimate?") { editor = .explanation }
                    }
                }.font(.subheadline.weight(.semibold)).paceButton()
            }.padding(16)
        }
    }

    private var estimateValue: some View {
        Text(estimateText).font(.title2.bold()).monospacedDigit()
    }

    @ViewBuilder
    private var coverage: some View {
        if let scheduledPercent {
            Text("\(scheduledPercent)% scheduled").font(.caption.weight(.medium))
                .monospacedDigit().foregroundStyle(palette.success)
        }
    }

    private var actionPlan: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                heading("Action plan")
                Spacer()
                Button("Edit steps") {
                    stepDraft = steps
                    editor = .steps
                }.font(.subheadline.weight(.semibold)).paceButton()
            }.padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 0) {
                if steps.isEmpty {
                    Text("No steps available").foregroundStyle(palette.secondary).padding(16)
                }
                ForEach(steps) { step in
                    let checked = isComplete(step)
                    Button {
                        edits.stepCompletion[step.id] = !checked
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: checked ? "checkmark.square.fill" : "square")
                                .font(.title3).foregroundStyle(checked ? palette.accent : palette.secondary)
                                .accessibilityHidden(true)
                            Text(step.title).strikethrough(checked)
                                .foregroundStyle(checked ? palette.secondary : Color.primary)
                            Spacer()
                            if let minutes = step.minutes {
                                Text("\(minutes) min").font(.subheadline.monospacedDigit())
                                    .foregroundStyle(palette.secondary)
                            }
                        }.padding(.horizontal, 16).padding(.vertical, 8)
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(checked ? "Completed" : "Incomplete")
                    if step.id != steps.last?.id { Divider().padding(.leading, 16) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .paceCard()
        }
    }

    private var scheduledSessions: some View {
        section("Scheduled sessions") {
            VStack(spacing: 0) {
                ForEach(sessions) { session in
                    HStack {
                        Text("\(session.startsAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().inTimeZone(calendar.timeZone))) \(session.time(in: calendar))")
                            .monospacedDigit()
                        Spacer()
                        if session.id.hasPrefix("local-") && !assignment.isCompleted {
                            Button("Edit") { sessionDraft = session }.paceButton()
                        }
                        if let status = session.publicationStatus {
                            Text(status == .published ? "Published" : "Proposed")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(status == .published ? palette.success : palette.accent)
                        }
                    }.padding(.horizontal, 16).padding(.vertical, 12)
                    if session.id != sessions.last?.id { Divider().padding(.leading, 16) }
                }
            }
        }
    }

    private var actions: some View {
        let layout = dynamicType.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
        return layout {
            if let onResumeFocus {
                Button(action: onResumeFocus) {
                    Label("Return to Focus", systemImage: "timer").frame(maxWidth: .infinity)
                }.paceButton(prominent: true)
            } else if !assignment.isCompleted {
                Button {
                    if let nextStep { onStepFocus(nextStep) }
                    else { onSessionFocus() }
                } label: {
                    Label(nextStep == nil ? "Start focus" : "Start next step", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }.paceButton(prominent: true)
            }
            Button("Review plan", action: onReviewPlan).paceButton()
        }
        .controlSize(.large)
        .frame(maxWidth: 620)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
    }

    private func isComplete(_ step: InboxAssignment.Step) -> Bool {
        edits.stepCompletion[step.id] ?? step.isCompleted ?? false
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(palette.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func section<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            heading(title).padding(.horizontal, 4)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .paceCard()
        }
    }

    private func editorSheet(_ selection: Editor) -> some View {
        NavigationStack {
            Group {
                switch selection {
                case .estimate:
                    Form {
                        Section("Estimated minutes") {
                            TextField("Minutes", text: $estimateInput).keyboardType(.numberPad)
                            Slider(value: Binding(
                                get: { min(240, max(1, Double(estimateInput) ?? 1)) },
                                set: { estimateInput = String(Int($0.rounded())) }
                            ), in: 1...240, step: 1) {
                                Text("Estimated minutes")
                            } minimumValueLabel: {
                                Text("1")
                            } maximumValueLabel: {
                                Text("240")
                            }
                        }
                        if edits.estimateMinutes != nil {
                            Button("Restore original estimate") {
                                edits.estimateMinutes = nil
                                editor = nil
                            }
                        }
                    }.navigationTitle("Edit estimate")
                case .steps:
                    Form {
                        ForEach($stepDraft) { $step in
                            TextField("Step", text: $step.title, axis: .vertical)
                                .accessibilityIdentifier("stepDraftTitle")
                        }.onDelete { stepDraft.remove(atOffsets: $0) }
                        Button("Add step") {
                            stepDraft.append(.init(id: UUID().uuidString, title: ""))
                        }
                    }.navigationTitle("Edit steps")
                case .explanation:
                    ScrollView { Text(estimateExplanation).padding(20) }
                        .navigationTitle("Why this estimate?")
                case .instructions:
                    ScrollView { Text(assignment.instructions ?? "").padding(20) }
                        .navigationTitle("Assignment instructions")
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(selection == .estimate || selection == .steps ? "Cancel" : "Done") { editor = nil }
                }
                if selection == .estimate || selection == .steps {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            if selection == .estimate { edits.estimateMinutes = Int(estimateInput) }
                            else { edits.steps = stepDraft }
                            editor = nil
                        }
                        .disabled(selection == .estimate
                            ? (Int(estimateInput) ?? 0) <= 0
                            : stepDraft.contains { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                    }
                }
            }
        }
    }
}

private struct SessionEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var plan: StudyPlan
    @State var draft: StudyTask
    @State private var removing = false

    private var existing: Bool { plan.sessions.contains { $0.id == draft.id } }
    private var end: Date { draft.startsAt.addingTimeInterval(Double(draft.minutes) * 60) }
    private var preferences: PlanningPreferences { plan.preferences ?? PlanningPreferences() }
    private var dailyMinutes: Int {
        plan.activeSessions.filter {
            $0.id != draft.id && preferences.calendar.isDate($0.startsAt, inSameDayAs: draft.startsAt)
        }.reduce(draft.minutes) { $0 + $1.minutes }
    }

    private var occupiedHours: Set<Int> {
        let calendar = preferences.calendar
        var hours = Set<Int>()
        var cursor = draft.startsAt
        while cursor < end {
            hours.insert(calendar.component(.hour, from: cursor))
            guard let boundary = calendar.dateInterval(of: .hour, for: cursor)?.end,
                  boundary > cursor else { break }
            cursor = boundary
        }
        return hours
    }

    private var needsBreak: Bool {
        let gap = Double(preferences.breakMinutes ?? 0) * 60
        guard gap > 0 else { return false }
        return plan.activeSessions.contains {
            $0.id != draft.id && $0.startsAt < end.addingTimeInterval(gap) &&
                $0.startsAt.addingTimeInterval(Double($0.minutes) * 60 + gap) > draft.startsAt
        }
    }

    private var overlaps: Bool {
        plan.activeSessions.contains {
            $0.id != draft.id && $0.startsAt < end &&
            $0.startsAt.addingTimeInterval(Double($0.minutes) * 60) > draft.startsAt
        } || plan.busyEvents.contains { $0.interval.start < end && $0.interval.end > draft.startsAt }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(draft.title) {
                    DatePicker("Starts", selection: $draft.startsAt)
                    Stepper("\(draft.minutes) min", value: $draft.minutes, in: 1...480, step: 5)
                    Toggle("Pin time", isOn: Binding(get: { draft.isPinned == true }, set: { draft.isPinned = $0 }))
                    Text("Ends \(end.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: preferences.timeZone))). Saved in Pace only.").font(.footnote)
                    if let due = draft.dueAt, end > due {
                        Label("Ends after the deadline", systemImage: "exclamationmark.triangle")
                    }
                    else if let due = draft.dueAt, due.timeIntervalSince(end) < Double(preferences.bufferMinutes * 60) {
                        Label("Ends inside your deadline buffer", systemImage: "clock")
                    }
                    if dailyMinutes > preferences.dailyLimit {
                        Label("\(dailyMinutes) min planned exceeds your daily limit of \(preferences.dailyLimit) min.",
                              systemImage: "exclamationmark.triangle")
                    }
                    if let hours = preferences.studyHours, occupiedHours.contains(where: { !hours.contains($0) }) {
                        Label("Falls outside your study hours", systemImage: "sun.max")
                    }
                    if let hours = preferences.quietHours, occupiedHours.contains(where: hours.contains) {
                        Label("Falls during your quiet hours", systemImage: "moon")
                    }
                    if needsBreak && !overlaps {
                        Label("Leaves less than your preferred break between sessions", systemImage: "cup.and.saucer")
                    }
                    if overlaps {
                        Label("Choose a time outside other sessions and busy events.", systemImage: "calendar")
                    }
                }
                if existing {
                    Button("Remove session", role: .destructive) { removing = true }
                        .confirmationDialog("Remove this session?", isPresented: $removing) {
                            Button("Remove", role: .destructive) { commit(remove: true) }
                        }
                }
            }
            .navigationTitle(existing ? "Edit session" : "Schedule session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { commit(remove: false) }.disabled(overlaps)
                }
            }
        }
    }

    private func commit(remove: Bool) {
        var updated = plan
        updated.sessions.removeAll { $0.id == draft.id }
        if remove { updated.completed.remove(draft.id) }
        else { updated.sessions.append(draft) }
        if let index = updated.assignments.firstIndex(where: { $0.id == draft.assignmentID }) {
            updated.assignments[index].scheduleStatus = updated.sessions.contains {
                $0.assignmentID == draft.assignmentID
            } ? .scheduled : nil
        }
        plan = updated
        let saved = plan.sessions.first { $0.id == draft.id }
        if remove ? saved == nil : saved?.startsAt == draft.startsAt && saved?.minutes == draft.minutes
            && saved?.isPinned == draft.isPinned {
            dismiss()
        }
    }
}

private struct PlanPreview: View {
    let assignment: InboxAssignment
    let notes: String?
    let replacing: Bool
    let apply: (PlanSuggestion, Bool) -> Void

    @EnvironmentObject private var auth: PaceAuth
    @Environment(\.dismiss) private var dismiss
    @State private var suggestion: PlanSuggestion?
    @State private var loading = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                if let suggestion {
                    Section("Study guide") {
                        StudyOverview(guide: suggestion.guide, expanded: true)
                        Text(suggestion.guide.rationale).font(.caption)
                        ForEach(suggestion.guide.concepts.indices, id: \.self) { i in
                            Text(verbatim: suggestion.guide.concepts[i])
                        }
                        Text(verbatim: suggestion.guide.example)
                        ForEach(suggestion.guide.missing.indices, id: \.self) { i in
                            Text(verbatim: suggestion.guide.missing[i])
                        }
                    }
                    Section("Suggested steps · \(suggestion.total) min") {
                        ForEach(suggestion.steps.indices, id: \.self) { index in
                            let step = suggestion.steps[index]
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: step.title).font(.headline)
                                Text("\(step.minutes) min").font(.subheadline)
                                Text(verbatim: "“" + step.evidence + "”").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Section {
                        Button("Save study guide only") { apply(suggestion, false) }
                        Text(replacing ? "Applying replaces all steps, including completed ones, and updates the estimate." : "Applying saves these steps and updates the estimate.")
                        Button(replacing ? "Replace steps and estimate" : "Apply plan") { apply(suggestion, true) }
                    }
                } else {
                    Section {
                        Text(assignment.title).font(.headline)
                        Text("Pace sends the assignment title, instructions and saved study material to OpenRouter and its model provider. Review the suggested steps and estimate before saving.")
                        if assignment.instructions?.isEmpty != false {
                            Text("Only the title is available. Expect a general plan.").foregroundStyle(.secondary)
                        }
                        if let problem { Text(problem).foregroundStyle(.red) }
                        if loading {
                            ProgressView("Generating plan…")
                        } else {
                            Button(problem == nil ? "Generate plan" : "Try again") { loading = true }
                        }
                    }
                }
            }
            .navigationTitle("Plan with AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task(id: loading) {
                guard loading else { return }
                problem = nil
                defer { loading = false }
                do {
                    let material = notes.flatMap { $0.isEmpty ? nil : "Study material:\n" + $0 }
                    let source = [assignment.instructions, material].compactMap { $0 }.joined(separator: "\n\n")
                    suggestion = try await auth.suggestPlan(title: assignment.title, instructions: source)
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
    }
}
