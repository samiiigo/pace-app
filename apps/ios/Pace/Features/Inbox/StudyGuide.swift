import SwiftUI
import UniformTypeIdentifiers
import CoreText

struct StudyGuide: Codable {
    let summary: String
    let complexity: Int
    let rationale: String
    let concepts: [String]
    let example: String
    let missing: [String]

    static func requirements(_ text: String) -> [String] {
        text.replacingOccurrences(of: #"(?<=[.!?])\s+"#, with: "\n", options: .regularExpression)
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in
                let options: String.CompareOptions = [.caseInsensitive, .regularExpression]
                return line.range(of: #"^if (you|we)\b"#, options: options) == nil &&
                    line.range(of: #"\b(write|submit|complete|prepare|design|create|read|explain|analyze|compare|solve|build|upload|present|answer|post|review|implement|run|include|show|attach|calculate|provide|must|required|do not (submit|include|share|upload|use)|don't (submit|include|share|upload|use))\b"#,
                               options: options) != nil
            }
    }

    init(_ item: InboxAssignment, edits: AssignmentEdits) {
        if let saved = edits.guide, edits.guideTitle == item.title,
           edits.guideInstructions == item.instructions {
            self = saved
            return
        }
        let text = item.title + " " + (item.instructions ?? "")
        func matches(_ words: String) -> Bool {
            text.range(of: "\\b(" + words + ")\\b", options: [.regularExpression, .caseInsensitive]) != nil
        }
        let steps = edits.steps ?? item.detailSteps
        let prompt = (item.instructions ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        let demand = matches("synthesize|research|capstone|prove|design|implement|evaluate|thesis") ? 3 :
            matches("analyze|compare|explain|lab|essay|calculate|solve|exam|project") ? 2 : 0
        let actions = Self.requirements(item.instructions ?? "")
        let draft = actions.isEmpty ? (prompt.isEmpty ? steps.prefix(2).map(\.title).joined(separator: " · ") : prompt) :
            actions.prefix(2).joined(separator: " ")
        summary = draft.isEmpty ? "Complete \(item.title) for \(item.course). Check the required format and submission details." :
            String(draft.prefix(200)) + (draft.count > 200 ? "…" : "")
        let scope = max(steps.count, actions.count)
        let minutes = edits.estimateMinutes ?? item.estimatedTotal ?? 0
        let effort = minutes >= 180 ? 3 : minutes >= 90 ? 2 : minutes >= 45 ? 1 : 0
        complexity = min(10, 2 + demand + (scope >= 5 ? 2 : scope >= 2 ? 1 : 0) + effort)
        let kind = demand == 3 ? "Advanced analysis or design" : demand == 2 ? "Applied reasoning" : "Routine work"
        let count = scope == 0 ? "Scope unclear" : "\(scope) action" + (scope == 1 ? "" : "s")
        rationale = kind + " · " + count + (minutes > 0 ? " · \(minutes) min estimated" : "")
        if matches("screen ?grab|screen ?shot") {
            concepts = ["Capture the requested confirmation before leaving the page. On Face ID devices, press the side and volume up buttons together. On devices with a Home button, press Home and the side or top button together.",
                        "Crop out responses, unrelated tabs and personal information. Verify that the confirmation is readable and submit the image in the requested format."]
            example = ""
        } else if matches("presentation|present|slides|speech") {
            concepts = ["Start with the central question and a one-sentence answer. Pair each main claim with a visual or supporting quotation."]
            example = "Structure: question, context, evidence, interpretation, conclusion and references. Time the talk aloud and check that your slides open."
        } else if matches("bibliography|literature review|annotated sources|research") {
            concepts = ["Identify the main terms in the question. Search the assigned readings for those terms and record the author, date and page for each passage."]
            example = "Make a table with a row per claim and columns for source, page, method, finding and limitation. Explain why the findings agree or conflict."
        } else if matches("essay|paper|argument|thesis|discussion|post|reflection") {
            concepts = ["Draft a one-sentence claim. Pair each main point with a passage and explain how it supports your response."]
            example = "Outline: claim → evidence and page number → interpretation → connection to the prompt. Check citation style."
        } else if matches("code|debug|programming|implement|software|function|tests?") {
            concepts = ["List inputs, expected outputs and constraints. Test a typical value, a boundary and an invalid input."]
            example = "For a valid range of 1–10, try 1, 5, 10 and 11. Record expected and actual outputs and explain differences."
        } else if matches("lab|experiment|data|graph|calculate|solve|equation") {
            concepts = ["List the known values with units, the unknown and the relationship that connects them. Separate observations from interpretations."]
            example = "For 60 km in 2 hours, average speed = distance ÷ time = 30 km/h. Multiply by time to check the distance."
        } else if matches("quiz|exam|midterm|finals|read|study|chapter") {
            concepts = ["Turn each heading into a question. Answer from memory, check against the reading and record what you missed."]
            example = "For each term, write a definition, an example and a similar term you might confuse it with. Retest without notes."
        } else {
            concepts = ["Identify the requested result. Match each requirement to a specific part of your work and check the final file format."]
            example = ""
        }
        var gaps: [String] = []
        if prompt.isEmpty { gaps.append("Get the full prompt and grading criteria from your course.") }
        if matches("attachment|attached|rubric|slides?|textbook|worksheet|chapter|handout|dataset|video|pdf") {
            gaps.append("Check the original course for files and readings. The PDF includes only text saved in Pace.")
        }
        missing = gaps
    }
}

struct StudyOverview: View {
    let guide: StudyGuide
    var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    ForEach(1...10, id: \.self) { mark in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(mark <= guide.complexity ? Color.accentColor : Color.secondary.opacity(0.2))
                            .frame(width: 7, height: 8)
                    }
                }.accessibilityHidden(true)
                Text("Complexity \(guide.complexity)/10").font(.caption.weight(.semibold)).monospacedDigit()
            }
            Text(verbatim: guide.summary).font(expanded ? .body : .subheadline)
                .foregroundStyle(expanded ? Color.primary : Color.secondary)
                .lineLimit(expanded ? nil : 3)
        }
        .multilineTextAlignment(.leading)
    }
}

extension StudyPlan {
    func guide(for item: InboxAssignment) -> StudyGuide {
        StudyGuide(item, edits: assignmentEdits[item.id] ?? AssignmentEdits())
    }

    func guide(for task: StudyTask) -> StudyGuide {
        let item = assignments.first { $0.id == task.assignmentID } ?? inboxAssignments.first { $0.id == task.assignmentID }
        return guide(for: item ?? InboxAssignment(id: task.assignmentID, title: task.assignment, course: task.course))
    }
}

struct StudyPDF: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    let data: Data

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }

    init(item: InboxAssignment, edits: AssignmentEdits, calendar: Calendar) {
        let guide = StudyGuide(item, edits: edits)
        let text = NSMutableAttributedString()
        let blue = UIColor(red: 0.08, green: 0.38, blue: 0.72, alpha: 1)
        let ink = UIColor(red: 0.09, green: 0.19, blue: 0.29, alpha: 1)
        func append(_ value: String, size: CGFloat = 11, bold: Bool = false, color: UIColor? = nil) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 3
            paragraph.paragraphSpacing = 8
            text.append(NSAttributedString(string: value + "\n", attributes: [
                .font: UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular),
                .foregroundColor: color ?? ink, .paragraphStyle: paragraph
            ]))
        }
        func section(_ heading: String, _ lines: [String]) {
            guard !lines.isEmpty else { return }
            append(heading, size: 15, bold: true, color: blue)
            for line in lines { append(line) }
        }
        append("PACE    /    STUDY GUIDE", size: 10, bold: true, color: blue)
        append(item.title, size: 24, bold: true)
        let due = item.dueAt.map { $0.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: calendar.timeZone)) }
        let minutes = edits.estimateMinutes ?? item.estimatedTotal
        append([item.course, due.map { "Due " + $0 }, minutes.map { "\($0) min" }].compactMap { $0 }.joined(separator: "   •   "))
        append("Complexity   \(guide.complexity)/10", bold: true, color: blue)
        append(guide.summary, size: 13)
        append(guide.rationale, size: 10)
        section("Study notes", guide.concepts)
        if !guide.example.isEmpty { section("Example", [guide.example]) }
        section("Materials to gather", guide.missing)
        section("Deliverables", (item.deliverables ?? []).map { [$0.title, $0.evidence].compactMap { $0 }.joined(separator: " · ") })
        let steps = edits.steps ?? item.detailSteps
        let actions = steps.enumerated().map { index, step in
            let done = edits.stepCompletion[step.id] ?? step.isCompleted ?? false
            return "\(index + 1).  " + step.title + (step.minutes.map { "  ·  \($0) min" } ?? "") + (done ? "  ·  Done" : "")
        }
        let instructions = item.instructions ?? ""
        let capture = (item.title + " " + instructions).range(of: #"\b(screen ?grab|screen ?shot)\b"#,
            options: [.caseInsensitive, .regularExpression]) != nil
        let requirements = capture ? ["Capture the requested proof", "Check readability and remove private details", "Upload the image and confirm submission"] :
            StudyGuide.requirements(instructions)
        let fallback = ["Confirm the requirements", "Gather materials", "Complete and review the work"]
        let checklist = (requirements.isEmpty ? fallback : requirements).enumerated().map { index, line in "\(index + 1).  " + line }
        section("Checklist", actions.isEmpty ? checklist : actions)
        if !instructions.isEmpty { section("Original instructions", [instructions]) }
        if let notes = edits.notes, !notes.isEmpty { section("Your study material", [notes]) }
        if let url = item.canvasURL, url.scheme == "https" { section("Canvas assignment", [url.absoluteString]) }

        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let path = CGPath(rect: CGRect(x: 52, y: 60, width: 508, height: 680), transform: nil)
        data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { renderer in
            var offset = 0
            var page = 1
            while offset < text.length {
                renderer.beginPage()
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
                let count = CTFrameGetVisibleStringRange(frame).length
                guard count > 0 else { break }
                let context = renderer.cgContext
                context.saveGState()
                context.translateBy(x: 0, y: bounds.height)
                context.scaleBy(x: 1, y: -1)
                context.textMatrix = .identity
                CTFrameDraw(frame, context)
                context.restoreGState()
                ("Pace    /    Study guide     •     \(page)" as NSString).draw(at: CGPoint(x: 52, y: 753),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: ink])
                offset += count
                page += 1
            }
        }
    }
}

struct StudyCard: View {
    let item: InboxAssignment
    @Binding var edits: AssignmentEdits
    let generate: () -> Void
    @Environment(\.calendar) private var calendar
    @State private var draft = ""
    @State private var editing = false
    @State private var exporting = false
    @State private var pdf: StudyPDF?
    @State private var failed = false

    var body: some View {
        let guide = StudyGuide(item, edits: edits)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Study guide").font(.headline)
                Spacer()
                Button(edits.notes?.isEmpty == false ? "Edit material" : "Add material") {
                    draft = edits.notes ?? ""
                    editing = true
                }.font(.subheadline)
            }
            StudyOverview(guide: guide, expanded: true)
            Text(verbatim: guide.rationale).font(.caption).foregroundStyle(.secondary)
            DisclosureGroup("Study notes and examples") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(guide.concepts.indices, id: \.self) { i in Text(verbatim: guide.concepts[i]) }
                    if !guide.example.isEmpty { Text(verbatim: guide.example) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }
            ForEach(guide.missing.indices, id: \.self) { i in
                Text(verbatim: guide.missing[i]).font(.footnote).foregroundStyle(.secondary)
            }
            if let notes = edits.notes, !notes.isEmpty {
                DisclosureGroup("Your study material") { Text(verbatim: notes).textSelection(.enabled) }
            }
            ViewThatFits(in: .horizontal) {
                HStack { exportButton; Button("Plan with AI", action: generate).buttonStyle(.bordered) }
                VStack { exportButton; Button("Plan with AI", action: generate).buttonStyle(.bordered) }
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).paceCard()
        .sheet(isPresented: $editing) {
            NavigationStack {
                Form {
                    Section("Notes, readings or rubric text") {
                        TextEditor(text: $draft).frame(minHeight: 200)
                        Text("Pace includes this text in your PDF. Editing resets the AI summary and score.").font(.caption)
                    }
                }.navigationTitle("Study material").navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") {
                                let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                                if value != (edits.notes ?? "") {
                                    var updated = edits
                                    updated.notes = value
                                    updated.guide = nil
                                    updated.guideTitle = nil
                                    updated.guideInstructions = nil
                                    edits = updated
                                }
                                editing = false
                            }
                        }
                    }
            }
        }
        .fileExporter(isPresented: $exporting, document: pdf, contentType: .pdf,
                      defaultFilename: item.title.replacingOccurrences(of: "/", with: "-") + " - Study guide") { result in
            if case .failure = result { failed = true }
            pdf = nil
        }
        .alert("Couldn’t save your PDF. Choose another location and try again.", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
    }

    private var exportButton: some View {
        Button("Save PDF", systemImage: "arrow.down.doc") {
            pdf = StudyPDF(item: item, edits: edits, calendar: calendar)
            exporting = true
        }.buttonStyle(.borderedProminent)
    }
}
