import AuthenticationServices
import CryptoKit
import Foundation
import Security
import SwiftUI

struct PaceIdentity: Codable, Equatable {
    let id: UUID
    let email: String?
}

private struct NativeSession: Codable {
    let accessToken: String
    let refreshToken: String
    var fields: [String: String] { ["accessToken": accessToken, "refreshToken": refreshToken] }
}

struct PlanSuggestion: Decodable {
    let guide: StudyGuide
    struct Step: Decodable {
        let title: String
        let minutes: Int
        let evidence: String
    }
    let steps: [Step]
    var total: Int { steps.reduce(0) { $0 + $1.minutes } }
}

private struct AuthResponse: Decodable {
    let user: PaceIdentity?
    let accessToken: String?
    let refreshToken: String?
    let verificationRequired: Bool?
    let url: URL?
    let detail: String?
    let code: String?
}

private struct SignInError: LocalizedError {
    let message: String
    var code: String? = nil
    var errorDescription: String? { message }
}

private enum SessionKeychain {
    static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "app.pace.planner.auth",
        kSecAttrAccount as String: "session"
    ]

    static func read() throws -> NativeSession? {
        var attributes = query
        attributes[kSecReturnData as String] = true
        attributes[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(attributes as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data else {
            throw SignInError(message: "Couldn’t read your secure session. Unlock your device and retry.")
        }
        return try JSONDecoder().decode(NativeSession.self, from: bytes)
    }

    static func save(_ session: NativeSession) throws {
        let bytes = try JSONEncoder().encode(session)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: bytes] as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = query
            attributes[kSecValueData as String] = bytes
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else {
                throw SignInError(message: "Couldn’t save your secure session.")
            }
        } else if status != errSecSuccess {
            throw SignInError(message: "Couldn’t save your secure session.")
        }
    }

    static func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SignInError(message: "Couldn’t clear your secure session. Try again.")
        }
    }
}

private final class AuthTransport: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class PaceAuth: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    @Published private(set) var user: PaceIdentity?
    @Published private(set) var preview = false
    @Published private(set) var loading = true
    @Published var error: String?
    private var restoring = false
    private var session: NativeSession?
    private var browser: ASWebAuthenticationSession?
    private let http = URLSession(configuration: .ephemeral, delegate: AuthTransport(), delegateQueue: nil)

    private var api: URL? {
        let configured = ProcessInfo.processInfo.environment["PACE_API_BASE_URL"] ??
            Bundle.main.object(forInfoDictionaryKey: "PACE_API_BASE_URL") as? String
        #if DEBUG && targetEnvironment(simulator)
        let address = configured.flatMap { $0.isEmpty ? nil : $0 } ?? "http://127.0.0.1:8000"
        #else
        guard let address = configured, !address.isEmpty else { return nil }
        #endif
        guard let url = URL(string: address), let host = url.host,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/" else { return nil }
        #if DEBUG && targetEnvironment(simulator)
        guard url.scheme == "https" || (url.scheme == "http" && ["localhost", "127.0.0.1"].contains(host)) else { return nil }
        #else
        guard url.scheme == "https" else { return nil }
        #endif
        return url.appending(path: "v1/native-auth")
    }

    private func call(_ path: String, _ data: [String: String] = [:]) async throws -> AuthResponse {
        guard let api else { throw SignInError(message: "Pace’s API is not configured.") }
        var request = URLRequest(url: api.appending(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        request.httpBody = try JSONEncoder().encode(data)
        let (bytes, response) = try await http.data(for: request)
        let result = try? JSONDecoder().decode(AuthResponse.self, from: bytes)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status), let result else {
            throw SignInError(message: result?.detail ?? "Couldn’t complete sign-in. Try again.", code: result?.code)
        }
        return result
    }

    func suggestPlan(title: String, instructions: String) async throws -> PlanSuggestion {
        guard let api else { throw SignInError(message: "Pace’s API is not configured.") }
        var request = URLRequest(url: api.appending(path: "assignment-plan"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let session, !preview {
            request.setValue("Bearer " + session.accessToken, forHTTPHeaderField: "Authorization")
        }
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 45
        request.httpBody = try JSONEncoder().encode(["title": title, "instructions": instructions])
        let (bytes, response) = try await http.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            let error = try? JSONDecoder().decode(AuthResponse.self, from: bytes)
            throw SignInError(message: error?.detail ?? "Couldn’t generate a plan. Try again.")
        }
        return try JSONDecoder().decode(PlanSuggestion.self, from: bytes)
    }

    private func accept(_ result: AuthResponse, previous: NativeSession? = nil) throws {
        guard let user = result.user else { throw SignInError(message: "No verified account was returned.") }
        let tokens: NativeSession
        if let access = result.accessToken, let refresh = result.refreshToken {
            tokens = NativeSession(accessToken: access, refreshToken: refresh)
        } else if let previous { tokens = previous }
        else { throw SignInError(message: "No secure session was returned.") }
        try SessionKeychain.save(tokens)
        session = tokens
        self.user = user
        #if DEBUG
        UserDefaults.standard.removeObject(forKey: "pace.auth.preview")
        #endif
        preview = false
        error = nil
    }

    func restore() async {
        guard !restoring, !preview else { return }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "pace.auth.preview") { usePreview(); return }
        #endif
        restoring = true
        defer { restoring = false; loading = false }
        do {
            guard let tokens = try SessionKeychain.read() else { return }
            let result = try await call("session", tokens.fields)
            if result.user == nil {
                try SessionKeychain.clear()
                session = nil
                user = nil
            } else { try accept(result, previous: tokens) }
        } catch {
            self.error = error.localizedDescription
            user = nil
        }
    }

    func authenticate(_ action: String, email: String, password: String, code: String) async throws -> Bool {
        var fields = ["email": email.trimmingCharacters(in: .whitespacesAndNewlines)]
        if ["login", "signup", "reset"].contains(action) { fields["password"] = password }
        if ["verify", "reset"].contains(action) { fields["code"] = code }
        let result = try await call(action, fields)
        if result.user != nil { try accept(result); return true }
        return false
    }

    func social(_ provider: String) async throws {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw SignInError(message: "Couldn’t start secure sign-in.")
        }
        func urlSafe(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let verifier = urlSafe(Data(bytes))
        let challenge = urlSafe(Data(SHA256.hash(data: Data(verifier.utf8))))
        let response = try await call("oauth/start", ["provider": provider, "challenge": challenge])
        guard let url = response.url, url.scheme == "https" else { throw SignInError(message: "Social sign-in is not configured.") }
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            browser = ASWebAuthenticationSession(url: url, callbackURLScheme: "app.pace.planner") { url, error in
                if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: error ?? SignInError(message: "Sign-in was canceled.")) }
            }
            browser?.presentationContextProvider = self
            if browser?.start() != true {
                continuation.resume(throwing: SignInError(message: "Couldn’t open the sign-in browser."))
            }
        }
        browser = nil
        guard callback.scheme == "app.pace.planner", callback.host == "auth", callback.path == "/callback",
              let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value else {
            throw SignInError(message: "Sign-in didn’t finish. Try again.")
        }
        try accept(try await call("oauth/finish", ["code": code, "verifier": verifier]))
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }

    func usePreview() {
        #if DEBUG
        UserDefaults.standard.set(true, forKey: "pace.auth.preview")
        preview = true
        user = nil
        error = nil
        loading = false
        #endif
    }

    func signOut() async {
        guard !restoring else { error = "Your session is updating. Retry sign-out shortly."; return }
        restoring = true
        defer { restoring = false }
        do {
            if preview {
                UserDefaults.standard.removeObject(forKey: "pace.auth.preview")
                preview = false; return
            }
            if let tokens = session { _ = try await call("logout", tokens.fields) }
            try SessionKeychain.clear()
            session = nil
            user = nil
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

struct AuthScreen: View {
    @ObservedObject var auth: PaceAuth
    @State private var mode = "login"
    @State private var email = ""
    @State private var password = ""
    @State private var code = ""
    @State private var pending = false
    @State private var notice: String?
    @State private var issue: String?

    private var heading: String {
        switch mode {
        case "signup": return "Create your account"
        case "verify": return "Verify your email"
        case "recover": return "Forgot password?"
        case "reset": return "Reset your password"
        default: return "Welcome back"
        }
    }
    private var action: String {
        switch mode {
        case "signup": return "Create account"
        case "verify": return "Verify email"
        case "recover": return "Send reset code"
        case "reset": return "Reset password"
        default: return "Sign in"
        }
    }
    private var passwordField: Bool { ["login", "signup", "reset"].contains(mode) }
    private var codeField: Bool { ["verify", "reset"].contains(mode) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 12) {
                    Image(systemName: "clock").font(.title2.bold()).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(.blue, in: RoundedRectangle(cornerRadius: 13))
                    Text("Pace").font(.title2.bold())
                }
                Text(heading).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                if ["login", "signup"].contains(mode) {
                    VStack(spacing: 10) {
                        Button("Continue with Google") { startSocial("google") }
                        Button("Continue with Microsoft") { startSocial("azure") }
                    }
                    .buttonStyle(.bordered).controlSize(.large).frame(maxWidth: .infinity)
                    Text("Or continue with email").font(.footnote).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Email address", text: $email)
                        .textContentType(.emailAddress).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    if codeField {
                        TextField("Verification code", text: $code).textContentType(.oneTimeCode)
                            .keyboardType(.numberPad).padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }
                    if passwordField {
                        SecureField(mode == "reset" ? "New password" : "Password", text: $password)
                            .textContentType(mode == "login" ? .password : .newPassword)
                            .padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }
                    if mode == "login" { Button("Forgot password?") { switchMode("recover") }.frame(maxWidth: .infinity, alignment: .trailing) }
                    if let issue = issue ?? auth.error { Text(issue).font(.footnote).foregroundStyle(.red) }
                    if auth.error != nil { Button("Retry saved session") { Task { await auth.restore() } } }
                    if let notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
                    Button { submit(mode) } label: {
                        Text(pending ? "Please wait…" : action).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(email.isEmpty || (passwordField && password.isEmpty) || (codeField && code.isEmpty))
                    if codeField { Button("Resend code") { submit(mode == "verify" ? "resend" : "recover") } }
                    Button(mode == "login" ? "Create an account" : "Back to sign in") { switchMode(mode == "login" ? "signup" : "login") }
                        .frame(maxWidth: .infinity)
                }
                #if DEBUG
                Divider()
                Button("Continue to local preview") { auth.usePreview() }.frame(maxWidth: .infinity)
                #endif
            }
            .disabled(pending)
            .padding(28).frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
        }
    }

    private func switchMode(_ value: String) {
        mode = value; password = ""; code = ""; issue = nil; notice = nil
    }

    private func submit(_ action: String) {
        pending = true; issue = nil; notice = nil
        Task {
            defer { pending = false; password = "" }
            do {
                if try await auth.authenticate(action, email: email, password: password, code: code) { return }
                switch action {
                case "signup": switchMode("verify")
                case "recover": switchMode("reset")
                case "resend": notice = "If eligible, a new code will arrive shortly."
                case "reset": switchMode("login"); notice = "Password updated. Sign in with your new password."
                default: break
                }
            } catch let failure as SignInError {
                if failure.code == "EMAIL_UNCONFIRMED" { switchMode("verify") }
                else { issue = failure.localizedDescription }
            } catch { issue = error.localizedDescription }
        }
    }

    private func startSocial(_ provider: String) {
        pending = true; issue = nil
        Task {
            defer { pending = false }
            do { try await auth.social(provider) }
            catch { issue = error.localizedDescription }
        }
    }
}
