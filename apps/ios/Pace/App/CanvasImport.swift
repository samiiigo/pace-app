import SwiftUI

struct CanvasImport: View {
    @Binding var plan: StudyPlan
    @State private var presented = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Canvas LMS")
            if let date = plan.lastSync {
                Text("Last import \(date.formatted())").font(.footnote)
            }
            #if DEBUG
            if let endpoint = CanvasClient.endpoint {
                Button("Import Canvas assignments") { presented = true }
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
        guard let address = ProcessInfo.processInfo.environment["PACE_API_BASE_URL"],
              let url = URL(string: address), let host = url.host,
              url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1"].contains(host)),
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        return url.appending(path: "api/canvas")
    }

    struct Course: Identifiable, Decodable { let id: Int; let name: String }
    struct Courses: Decodable { let courses: [Course] }
    struct Snapshot: Decodable {
        let importedAt: Date
        let assignments: [Item]
        struct Item: Decodable {
            let id, title, course: String
            let dueAt: Date?
            let url: URL
            let submitted: Bool
        }
    }
    struct Request: Encodable {
        let site, token: String
        let courseIds: [Int]?
    }
    struct Failure: Decodable, LocalizedError {
        let error: String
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
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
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
    @State private var courses: [CanvasClient.Course]?
    @State private var selected = Set<Int>()
    @State private var message: String?
    @State private var loading = false
    @State private var result: Int?

    var body: some View {
        NavigationStack {
            Form {
                if let result {
                    Text("Imported \(result) assignments. Open Inbox to review and schedule them.")
                } else if let courses {
                    Section("Select up to 100 courses") {
                        ForEach(courses) { course in
                            Button {
                                if !selected.insert(course.id).inserted { selected.remove(course.id) }
                            } label: {
                                Label(course.name, systemImage: selected.contains(course.id) ? "checkmark.circle.fill" : "circle")
                            }
                        }
                        Button("Change account") { self.courses = nil; selected = []; token = ""; message = nil }
                    }
                } else {
                    Section("Personal testing only") {
                        Text("Your token will be sent to \(endpoint.absoluteString) for this import only. Use only your own trusted server. Imported records stay on this device.")
                        TextField("Canvas site", text: $site).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Personal access token", text: $token)
                    }
                }
                if let message { Text(message).foregroundStyle(.secondary) }
                if loading { ProgressView("Contacting Canvas…") }
                else if result == nil {
                    Button(courses == nil ? "Load courses" : "Import assignments") { Task { await run() } }
                        .disabled(token.isEmpty || site.isEmpty || (courses != nil && !(1...100).contains(selected.count)))
                }
            }
            .disabled(loading)
            .navigationTitle("Canvas import")
            .toolbar { Button(result == nil ? "Cancel" : "Done") { dismiss() }.disabled(loading) }
            .interactiveDismissDisabled(loading)
        }
    }

    private func run() async {
        loading = true
        defer { loading = false }
        message = nil
        let body = CanvasClient.Request(site: site, token: token, courseIds: courses == nil ? nil : Array(selected))
        do {
            let client = CanvasClient()
            if courses == nil {
                let response = try await client.fetch(CanvasClient.Courses.self, at: endpoint, body: body)
                if response.courses.isEmpty { message = "No active student courses found." }
                else { courses = response.courses }
                return
            }
            let snapshot = try await client.fetch(CanvasClient.Snapshot.self, at: endpoint, body: body)
            var updated = plan
            for item in snapshot.assignments {
                var assignment = InboxAssignment(id: item.id, title: item.title, course: item.course)
                assignment.canvasURL = item.url
                assignment.canvasSubmissionStatus = item.submitted ? "Submitted or excused" : "Not submitted"
                assignment.dueAt = item.dueAt
                if let i = updated.assignments.firstIndex(where: { $0.id == item.id }) {
                    assignment.isCompleted = updated.assignments[i].isCompleted
                    assignment.scheduleStatus = updated.assignments[i].scheduleStatus
                }
                updated.upsert(assignment)
            }
            updated.lastSync = snapshot.importedAt
            plan = updated
            guard plan.lastSync == snapshot.importedAt else { message = "Couldn’t save. Try again."; return }
            token = ""
            result = snapshot.assignments.count
        } catch {
            message = error.localizedDescription
        }
    }
}
#endif
