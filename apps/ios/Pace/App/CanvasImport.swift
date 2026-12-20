import SwiftUI

// Only non-secret source identity and course selections persist in the workspace.
struct CanvasConnection: Codable {
    let host: String
    let accountId: String
    let courseIds: [String]
    var warnings: [String] = []
}

struct CanvasImport: View {
    @Binding var plan: StudyPlan
    @State private var presented = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Canvas LMS")
            if let date = plan.lastSync {
                Text("Last import \(date.formatted())").font(.footnote)
            }
            if let warnings = plan.canvasConnection?.warnings {
                ForEach(warnings, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
            }
            #if DEBUG
            if let endpoint = CanvasClient.endpoint {
                Button(plan.canvasConnection == nil && plan.lastSync == nil ? "Import Canvas coursework" : "Refresh Canvas coursework") { presented = true }
                    .sheet(isPresented: $presented) { ImportForm(plan: $plan, endpoint: endpoint) }
            } else {
                Text("Personal import server not configured").font(.footnote)
            }
            #else
            Text("Not connected").font(.footnote)
            #endif
        }.frame(maxWidth: .infinity, alignment: .leading).padding()
    }
}

#if DEBUG
private final class CanvasClient: NSObject, URLSessionTaskDelegate {
    static var endpoint: URL? {
        #if targetEnvironment(simulator)
        let address = ProcessInfo.processInfo.environment["PACE_API_BASE_URL"] ?? "http://127.0.0.1:8000"
        #else
        guard let address = ProcessInfo.processInfo.environment["PACE_API_BASE_URL"] else { return nil }
        #endif
        guard let url = URL(string: address), let host = url.host,
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1"].contains(host)),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        return url.appending(path: "v1/canvas/personal")
    }

    struct Course: Identifiable, Decodable { let id: String; let name: String; let code: String }
    struct Courses: Decodable {
        let host, accountId, accountName: String
        let courses: [Course]
    }
    struct Snapshot: Decodable {
        let importedAt: Date
        let host, accountId: String
        let courseIds: [String]
        let warnings: [String]
        let assignments: [Item]
        struct Item: Decodable {
            let id, title, course: String
            let dueAt: Date?
            let url: URL
            let submitted: Bool
            let kind, submissionStatus: String
            let instructions: String?
            let sourceIds: [String]

            var statusLabel: String {
                switch submissionStatus {
                case "submitted": return "Submitted"
                case "graded": return "Graded"
                case "excused": return "Excused"
                case "pending_review": return "Pending review"
                case "missing": return "Missing"
                case "not_submitted": return "Not submitted"
                case "not_applicable": return "Not graded"
                case "in_progress": return "In progress"
                default: return "Status unavailable"
                }
            }
        }
    }
    struct Request: Encodable {
        let site, token: String
        let courseIds: [String]?
        let expectedAccountId: String?
    }
    struct Failure: Decodable, LocalizedError {
        let error: String
        var code: String? = nil
        var errorDescription: String? { error }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func fetch<T: Decodable>(_ type: T.Type, at endpoint: URL, body: Request) async throws -> T {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 135
        configuration.timeoutIntervalForResource = 150
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let value = try decoder.singleValueContainer().decode(String.self)
            if let date = try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return date }
            return try Date(value, strategy: .iso8601)
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw (try? decoder.decode(Failure.self, from: data)) ?? Failure(error: "Check the Pace import server and retry.")
        }
        return try decoder.decode(type, from: data)
    }
}

private struct ImportForm: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var plan: StudyPlan
    let endpoint: URL
    @State private var site = "canvas.txstate.edu"
    @State private var token = ""
    @State private var discovery: CanvasClient.Courses?
    @State private var selected = Set<String>()
    @State private var message: String?
    @State private var loading = false
    @State private var result: Int?
    @State private var warnings: [String] = []

    private var priorHost: String? {
        plan.canvasConnection?.host ?? plan.assignments.compactMap { $0.canvasURL?.host }.first
    }

    var body: some View {
        NavigationStack {
            Form {
                if let result {
                    Text("Read \(result) coursework items. Open Inbox to review and schedule them.")
                    ForEach(warnings, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                } else if let discovery {
                    Section("Select up to 100 courses") {
                        Text("Signed in to Canvas as \(discovery.accountName)")
                        if discovery.courses.isEmpty { Text("No active student courses found.").foregroundStyle(.secondary) }
                        ForEach(discovery.courses) { course in
                            Button {
                                if selected.contains(course.id) { selected.remove(course.id) }
                                else if selected.count < 100 { selected.insert(course.id) }
                            } label: {
                                Label(course.name, systemImage: selected.contains(course.id) ? "checkmark.circle.fill" : "circle")
                            }
                        }
                        Button("Change credentials") { self.discovery = nil; selected = []; token = ""; message = nil }
                    }
                } else {
                    Section("Personal testing only") {
                        Text("Use only your own trusted Pace API. Your token is used for this import and never saved. Enter it again to refresh; coursework stays on this device.")
                        if priorHost != nil && plan.canvasConnection == nil {
                            Text("This older import has no account identity. Use the same Canvas account to preserve your work.").foregroundStyle(.secondary)
                        }
                        TextField("Canvas site", text: $site).textInputAutocapitalization(.never).autocorrectionDisabled().disabled(priorHost != nil)
                        SecureField("Personal access token", text: $token)
                    }
                }
                if let message { Text(message).foregroundStyle(.secondary) }
                if loading { ProgressView("Contacting Canvas…") }
                else if result == nil {
                    Button(discovery == nil ? "Load courses" : priorHost == nil ? "Import coursework" : "Refresh coursework") { Task { await run() } }
                        .disabled(token.isEmpty || site.isEmpty || (discovery != nil && !(1...100).contains(selected.count)))
                }
            }
            .disabled(loading)
            .navigationTitle("Canvas import")
            .onAppear { if let priorHost { site = priorHost } }
            .toolbar { Button(result == nil ? "Cancel" : "Done") { dismiss() }.disabled(loading) }
            .interactiveDismissDisabled(loading)
        }
    }

    private func run() async {
        loading = true
        defer { loading = false }
        message = nil
        let body = CanvasClient.Request(
            site: site,
            token: token.trimmingCharacters(in: .whitespacesAndNewlines),
            courseIds: discovery == nil ? nil : Array(selected),
            expectedAccountId: discovery?.accountId ?? plan.canvasConnection?.accountId
        )
        do {
            let client = CanvasClient()
            if discovery == nil {
                let response = try await client.fetch(CanvasClient.Courses.self, at: endpoint, body: body)
                if let priorHost, priorHost != response.host {
                    message = "Use the original Canvas site or erase the local workspace before switching."
                    return
                }
                discovery = response
                let previous = plan.canvasConnection?.courseIds
                selected = Set(response.courses.filter { previous?.contains($0.id) ?? true }.prefix(100).map(\.id))
                return
            }
            let snapshot = try await client.fetch(CanvasClient.Snapshot.self, at: endpoint, body: body)
            guard snapshot.accountId == discovery?.accountId, snapshot.host == discovery?.host,
                  priorHost == nil || priorHost == snapshot.host,
                  plan.canvasConnection == nil || plan.canvasConnection?.accountId == snapshot.accountId else {
                message = "Canvas account changed. Use the original account."
                return
            }
            var updated = plan
            for item in snapshot.assignments {
                // Only authoritative source fields change. Keep local estimates,
                // steps, completion, scheduling and edit overlays intact.
                let sourceIds = Set([item.id] + item.sourceIds)
                let previous = updated.assignments.first(where: { $0.id == item.id })
                    ?? updated.assignments.first(where: { candidate in
                        candidate.canvasURL != nil && !sourceIds.isDisjoint(with: [candidate.id] + (candidate.canvasSourceIds ?? []))
                    })
                var assignment = previous ?? InboxAssignment(id: item.id, title: item.title, course: item.course)
                assignment.title = item.title
                assignment.course = item.course
                assignment.canvasURL = item.url
                assignment.canvasKind = item.kind
                assignment.canvasSourceIds = sourceIds.union(previous?.canvasSourceIds ?? []).sorted()
                assignment.canvasSubmissionStatus = item.statusLabel
                assignment.dueAt = item.dueAt
                if let instructions = item.instructions { assignment.instructions = instructions }
                if previous == nil { assignment.isCompleted = item.submitted }
                updated.upsert(assignment)
            }
            updated.lastSync = snapshot.importedAt
            updated.canvasConnection = CanvasConnection(host: snapshot.host, accountId: snapshot.accountId,
                                                        courseIds: snapshot.courseIds, warnings: snapshot.warnings)
            plan = updated
            guard plan.lastSync == snapshot.importedAt else { message = "Couldn’t save. Try again."; return }
            token = ""
            warnings = snapshot.warnings
            result = snapshot.assignments.count
        } catch {
            if let failure = error as? CanvasClient.Failure {
                if failure.code == "CANVAS_TOKEN_INVALID" { token = ""; discovery = nil; selected = [] }
                if failure.code == "CANVAS_COURSES_CHANGED" || failure.code == "CANVAS_ACCOUNT_MISMATCH" { discovery = nil; selected = [] }
            }
            message = error.localizedDescription
        }
    }
}
#endif
