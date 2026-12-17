import SwiftUI

struct AssignmentEdits: Codable {
    var estimateMinutes: Int?
    var steps: [InboxAssignment.Step]?
    var stepCompletion: [InboxAssignment.Step.ID: Bool] = [:]
}

struct AssignmentDetail: View {
    let assignment: InboxAssignment
    let sourceTab: PaceTab
    let sessions: [StudyTask]
    @Binding var edits: AssignmentEdits
    let onBack: () -> Void
    let onSessionFocus: (() -> Void)?
    let onToggleCompletion: (() -> Void)?
    let onReviewPlan: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var editor: Editor?
    @State private var focusedStep: InboxAssignment.Step?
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
                if !sessions.isEmpty { scheduledSessions }
            }
            .padding(20)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(palette.background)
        .safeAreaInset(edge: .bottom, spacing: 0) { actions }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $editor, content: editorSheet)
        .sheet(item: $focusedStep) { FocusView(step: $0) }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(action: onBack) {
                    Label(sourceTab.rawValue, systemImage: "chevron.left")
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("assignmentBack")
                Spacer()
                Menu {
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
                        .frame(width: 44, height: 44)
                        .background(palette.card, in: Circle())
                }.accessibilityLabel("Assignment options")
            }.font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)

            Text(assignment.course).font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)
            Text(assignment.title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("assignmentTitle")
            if let due = assignment.dueAt {
                Text("Due \(due.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))")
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
                                .padding(.horizontal, 12)
                                .frame(minHeight: 44)
                                .background(palette.card, in: Capsule())
                        }.foregroundStyle(palette.accent)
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
                }.font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)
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
                }.font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)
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
            .background(palette.card, in: RoundedRectangle(cornerRadius: 24))
        }
    }

    private var scheduledSessions: some View {
        section("Scheduled sessions") {
            VStack(spacing: 0) {
                ForEach(sessions) { session in
                    HStack {
                        Text("\(session.startsAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) \(session.time)")
                            .monospacedDigit()
                        Spacer()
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
            if nextStep != nil || steps.isEmpty && onSessionFocus != nil {
                Button {
                    if let nextStep { focusedStep = nextStep }
                    else { onSessionFocus?() }
                } label: {
                    Label(nextStep == nil ? "Start focus" : "Start next step", systemImage: "play.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .padding(.horizontal, 12)
                        .foregroundStyle(palette.onAccent)
                        .background(palette.accent, in: Capsule())
                }
            }
            Button(action: onReviewPlan) {
                Text("Review plan").padding(.horizontal, 14).frame(minHeight: 44)
                    .foregroundStyle(palette.accent)
                    .background(palette.card, in: Capsule())
                    .overlay { Capsule().strokeBorder(palette.border) }
            }
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.plain)
        .frame(maxWidth: 620)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(palette.background)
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
                .background(palette.card, in: RoundedRectangle(cornerRadius: 24))
        }
    }

    private func editorSheet(_ selection: Editor) -> some View {
        NavigationStack {
            Group {
                switch selection {
                case .estimate:
                    Form {
                        TextField("Minutes", text: $estimateInput).keyboardType(.numberPad)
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
