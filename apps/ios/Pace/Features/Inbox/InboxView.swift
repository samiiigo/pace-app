import SwiftUI

struct InboxView: View {
    let plan: StudyPlan
    let now: Date
    let assignmentEdits: [InboxAssignment.ID: AssignmentEdits]
    let onSelect: (InboxAssignment) -> Void

    @Environment(\.calendar) private var calendar
    @Environment(\.colorScheme) private var scheme
    @Binding var manual: [InboxAssignment]
    @State private var filter = Filter.all
    @State private var search = ""
    @State private var showingAdd = false

    private enum Filter: String, CaseIterable {
        case all = "All"
        case dueSoon = "Due soon"
        case review = "Needs review"
        case completed = "Completed"
    }

    private var palette: TodayPalette { TodayPalette(scheme: scheme) }
    private var assignments: [InboxAssignment] { plan.inboxAssignments + manual }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let items = assignments
        let active = items.filter { !$0.isCompleted }
        let reviewCount = active.filter { $0.reviewReason != nil }.count
        let visible = items.filter(matches).sorted(by: comesBefore)
        let needsReview = visible.filter { $0.reviewReason != nil && !$0.isCompleted }
        let dueSoon = visible.filter { $0.reviewReason == nil && !$0.isCompleted && isDueSoon($0) }
        let upcoming = visible.filter { $0.reviewReason == nil && !$0.isCompleted && !isDueSoon($0) }
        let completed = visible.filter(\.isCompleted)

        VStack(alignment: .leading, spacing: 24) {
            header(active: active.count, review: reviewCount)
            controls(activeCount: active.count)

            if visible.isEmpty {
                emptyState(hasItems: !items.isEmpty)
            } else {
                assignmentGroup("Needs review", items: needsReview, showsReviewCount: true)
                assignmentGroup("Due soon", items: dueSoon)
                assignmentGroup("Upcoming", items: upcoming)
                assignmentGroup("Completed", items: completed)
            }
        }
        .sheet(isPresented: $showingAdd) {
            AddInboxAssignment { assignment in
                manual.append(assignment)
                search = ""
                filter = .all
            }
        }
    }

    private func header(active: Int, review: Int) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Inbox")
                    .font(.largeTitle.bold())
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("inboxTitle")
                let activeLabel = active == 1 ? "1 active item" : "\(active) active items"
                Text("\(activeLabel) · \(review) needs review")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.secondary)
            }
            Spacer(minLength: 0)
            Button { showingAdd = true } label: {
                Label("Add", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .foregroundStyle(palette.onAccent)
                    .background(palette.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Add assignment")
        }
    }

    private func controls(activeCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(palette.secondary)
                    .accessibilityHidden(true)
                TextField("Search assignments or courses", text: $search)
                    .font(.subheadline)
                    .submitLabel(.search)
                    .disableAutocorrection(true)
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(palette.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, search.isEmpty ? 16 : 0)
            .frame(minHeight: 44)
            .background(palette.card, in: Capsule())
            .overlay { Capsule().strokeBorder(palette.border).allowsHitTesting(false) }

            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    ForEach(Filter.allCases, id: \.self) { item in
                        let isSelected = item == filter
                        Button { filter = item } label: {
                            Text(item == .all ? "All (\(activeCount))" : item.rawValue)
                                .font(.caption.weight(.medium))
                                .fixedSize()
                                .padding(.horizontal, 11)
                                .padding(.vertical, 8)
                                .frame(minHeight: 36)
                                .foregroundStyle(isSelected ? palette.onAccent : palette.secondary)
                                .background(isSelected ? palette.accent : palette.card, in: Capsule())
                                .overlay { Capsule().strokeBorder(isSelected ? .clear : palette.border) }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
            .scrollIndicators(.hidden)
            .accessibilityLabel("Assignment filters")
        }
    }

    @ViewBuilder
    private func assignmentGroup(
        _ title: String, items: [InboxAssignment], showsReviewCount: Bool = false
    ) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.secondary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if showsReviewCount {
                        Label("\(items.count) to review", systemImage: "note.text")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .foregroundStyle(palette.warning)
                            .background(palette.warningBackground, in: Capsule())
                    }
                }
                .padding(.horizontal, 4)

                VStack(spacing: 0) {
                    ForEach(items) { assignment in
                        if assignment.id != items.first?.id {
                            Rectangle()
                                .fill(palette.border)
                                .frame(height: 1)
                                .accessibilityHidden(true)
                        }
                        Button { onSelect(assignment) } label: {
                            row(assignment)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(palette.card, in: RoundedRectangle(cornerRadius: 24))
                .clipShape(RoundedRectangle(cornerRadius: 24))
            }
        }
    }

    private func row(_ assignment: InboxAssignment) -> some View {
        let metadata = courseLine(for: assignment)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(metadata.text)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(metadata.color)
                Text(assignment.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Text(summary(for: assignment))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(palette.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(palette.secondary)
                .accessibilityHidden(true)
        }
        .padding(16)
        .contentShape(Rectangle())
    }

    private func courseLine(for assignment: InboxAssignment) -> (text: String, color: Color) {
        if let reason = assignment.reviewReason {
            return ("\(reason) · \(assignment.course)", palette.warning)
        }
        if let minutes = assignment.unscheduledMinutes, minutes > 0 {
            return ("\(assignment.course) · \(minutes)m unscheduled", palette.accent)
        }
        switch assignment.scheduleStatus {
        case .scheduled: return ("\(assignment.course) · Scheduled", palette.success)
        case .proposed: return ("\(assignment.course) · Proposed", palette.secondary)
        case nil:
            let label = assignment.dueAt == nil ? "\(assignment.course) · Undated" : assignment.course
            return (label, palette.secondary)
        }
    }

    private func summary(for assignment: InboxAssignment) -> String {
        var parts: [String] = []
        if let deadline = assignment.dueAt {
            let overdue = deadline < now && !assignment.isCompleted
            var format: Date.FormatStyle = isDueSoon(assignment) && !overdue
                ? .dateTime.weekday(.abbreviated).hour().minute()
                : .dateTime.month(.abbreviated).day().hour().minute()
            format.timeZone = calendar.timeZone
            let prefix = overdue ? "Overdue" : "Due"
            parts.append("\(prefix) \(deadline.formatted(format))")
        } else {
            parts.append("No due date")
        }
        let edits = assignmentEdits[assignment.id]
        let stepCount = (edits?.steps ?? assignment.detailSteps).count
        if stepCount > 0 { parts.append(stepCount == 1 ? "1 step" : "\(stepCount) steps") }
        if let minutes = edits?.estimateMinutes, minutes > 0 {
            parts.append("\(minutes) min")
        } else if let estimate = assignment.estimate, let upper = estimate.maximumMinutes,
                  upper > estimate.minimumMinutes {
            parts.append("\(estimate.minimumMinutes)–\(upper) min")
        } else if let minutes = assignment.estimatedTotal, minutes > 0 {
            parts.append("\(minutes) min")
        }
        if let status = assignment.canvasSubmissionStatus { parts.append("Canvas: \(status)") }
        return parts.joined(separator: " · ")
    }

    private func emptyState(hasItems: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !hasItems && filter == .all && query.isEmpty {
                Text("No assignments yet").font(.headline)
                Text("Add an assignment to get started.").foregroundStyle(palette.secondary)
            } else {
                Text("No matching assignments").font(.headline)
                Text("Try a different search or filter.").foregroundStyle(palette.secondary)
                Button("Clear filters") {
                    search = ""
                    filter = .all
                }
                .foregroundStyle(palette.accent)
            }
        }
        .font(.subheadline)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 24))
    }

    private func matches(_ assignment: InboxAssignment) -> Bool {
        if !query.isEmpty && !assignment.title.localizedStandardContains(query)
            && !assignment.course.localizedStandardContains(query) {
            return false
        }
        switch filter {
        case .all: return !assignment.isCompleted
        case .dueSoon: return !assignment.isCompleted && isDueSoon(assignment)
        case .review: return !assignment.isCompleted && assignment.reviewReason != nil
        case .completed: return assignment.isCompleted
        }
    }

    private func isDueSoon(_ assignment: InboxAssignment) -> Bool {
        InboxAssignment.isDueSoon(assignment.dueAt, now: now, calendar: calendar)
    }

    private func comesBefore(_ lhs: InboxAssignment, _ rhs: InboxAssignment) -> Bool {
        let lhsDue = lhs.dueAt ?? .distantFuture
        let rhsDue = rhs.dueAt ?? .distantFuture
        return lhsDue == rhsDue ? lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending : lhsDue < rhsDue
    }

}

private struct AddInboxAssignment: View {
    let onSave: (InboxAssignment) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var course = ""
    @State private var instructions = ""
    @State private var hasDeadline = false
    @State private var dueAt = Date.now

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedCourse: String { course.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Assignment") {
                    TextField("Title", text: $title)
                    TextField("Course", text: $course)
                    TextField("Instructions", text: $instructions, axis: .vertical)
                        .lineLimit(2...6)
                }
                Section("Deadline") {
                    Toggle("Set due date", isOn: $hasDeadline)
                    if hasDeadline {
                        DatePicker("Due", selection: $dueAt)
                    }
                }
            }
            .navigationTitle("Add assignment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(trimmedTitle.isEmpty || trimmedCourse.isEmpty)
                }
            }
        }
    }

    private func save() {
        var assignment = InboxAssignment(id: UUID().uuidString, title: trimmedTitle, course: trimmedCourse)
        assignment.dueAt = hasDeadline ? dueAt : nil
        let notes = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        assignment.instructions = notes.isEmpty ? nil : notes
        onSave(assignment)
        dismiss()
    }
}
