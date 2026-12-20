import Foundation

struct InboxAssignment: Identifiable, Codable {
    let id: String
    var title: String
    var course: String
    var dueAt: Date? = nil
    var instructions: String? = nil
    var steps: [String]? = nil
    var estimatedMinutes: Int? = nil
    var unscheduledMinutes: Int? = nil
    var scheduleStatus: ScheduleStatus? = nil
    var reviewReason: String? = nil
    var canvasSubmissionStatus: String? = nil
    var canvasKind: String? = nil
    var canvasSourceIds: [String]? = nil
    var canvasURL: URL? = nil
    var estimate: Estimate? = nil
    var actionSteps: [Step]? = nil
    var deliverables: [Deliverable]? = nil
    var isCompleted: Bool = false

    struct Estimate: Codable {
        let minimumMinutes: Int
        var maximumMinutes: Int? = nil
        var baselineMinutes: Int? = nil
        var explanation: String? = nil
        var confidence: String? = nil
    }

    struct Step: Identifiable, Codable {
        let id: String
        var title: String
        var minutes: Int? = nil
        var isCompleted: Bool? = nil
    }

    struct Deliverable: Identifiable, Codable {
        let id: String
        let title: String
        var evidence: String? = nil
    }

    var detailSteps: [Step] {
        actionSteps ?? (steps ?? []).enumerated().map { index, title in
            Step(id: "legacy-\(index)-\(title)", title: title)
        }
    }

    var estimatedTotal: Int? {
        // Use the upper bound for planning coverage when a range is available.
        estimate?.maximumMinutes ?? estimate?.minimumMinutes ?? estimatedMinutes
    }

    enum ScheduleStatus: String, Codable {
        case proposed, scheduled
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, course, dueAt, instructions, steps, estimatedMinutes, unscheduledMinutes
        case scheduleStatus, reviewReason, canvasSubmissionStatus, isCompleted
        case canvasURL, canvasKind, canvasSourceIds, estimate, actionSteps, deliverables
    }

    init(id: String, title: String, course: String) {
        self.id = id
        self.title = title
        self.course = course
    }

    // Importers can omit planning and progress fields until they have that data.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        course = try values.decode(String.self, forKey: .course)
        dueAt = try values.decodeIfPresent(Date.self, forKey: .dueAt)
        instructions = try values.decodeIfPresent(String.self, forKey: .instructions)
        steps = try values.decodeIfPresent([String].self, forKey: .steps)
        estimatedMinutes = try values.decodeIfPresent(Int.self, forKey: .estimatedMinutes)
        unscheduledMinutes = try values.decodeIfPresent(Int.self, forKey: .unscheduledMinutes)
        scheduleStatus = try values.decodeIfPresent(ScheduleStatus.self, forKey: .scheduleStatus)
        reviewReason = try values.decodeIfPresent(String.self, forKey: .reviewReason)
        canvasSubmissionStatus = try values.decodeIfPresent(String.self, forKey: .canvasSubmissionStatus)
        canvasURL = try values.decodeIfPresent(URL.self, forKey: .canvasURL)
        canvasKind = try values.decodeIfPresent(String.self, forKey: .canvasKind)
        canvasSourceIds = try values.decodeIfPresent([String].self, forKey: .canvasSourceIds)
        estimate = try values.decodeIfPresent(Estimate.self, forKey: .estimate)
        actionSteps = try values.decodeIfPresent([Step].self, forKey: .actionSteps)
        deliverables = try values.decodeIfPresent([Deliverable].self, forKey: .deliverables)
        isCompleted = try values.decodeIfPresent(Bool.self, forKey: .isCompleted) ?? false
    }

    static func isDueSoon(_ deadline: Date?, now: Date, calendar: Calendar) -> Bool {
        guard let deadline,
              let cutoff = calendar.date(byAdding: .day, value: 3, to: calendar.startOfDay(for: now))
        else { return false }
        return deadline < cutoff
    }
}

extension StudyPlan {
    var inboxAssignments: [InboxAssignment] {
        let importedIDs = Set(assignments.map(\.id))
        let scheduled = Dictionary(grouping: sessions, by: \.assignmentID)
        return assignments + scheduled.compactMap { id, sessions in
            guard !importedIDs.contains(id) else { return nil }
            let ordered = sessions.sorted { $0.startsAt < $1.startsAt }
            guard let first = ordered.first else { return nil }
            var assignment = InboxAssignment(id: id, title: first.assignment, course: first.course)
            assignment.dueAt = sessions.compactMap(\.dueAt).min()
            var seenSteps = Set<String>()
            let steps = ordered.flatMap(\.steps).filter { seenSteps.insert($0).inserted }
            assignment.steps = steps.isEmpty ? nil : steps
            assignment.estimatedMinutes = sessions.reduce(0) { $0 + $1.minutes }
            assignment.scheduleStatus = sessions.allSatisfy { $0.publicationStatus == .proposed } ? .proposed : .scheduled
            assignment.isCompleted = sessions.allSatisfy { completed.contains($0.id) }
            return assignment
        }
    }
}
