import WebKit
import Foundation
import UsageCore

/// Reads the Console's credit balance with its own saved sign-in: claude.ai's doesn't
/// open platform.claude.com. Read-only; used only while Settings › API Credits is on.
enum APICreditsAPI {
    enum Failure: Error { case signedOut, noAccess, noOrganization, unavailable }

    static let signInURL = URL(string: "https://platform.claude.com/login")!
    private static let host = "platform.claude.com"

    private static let jarURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClaudeUsageMonitor")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("console-cookies.json")
    }()

    private static func loadJar() -> [UsageAPI.SavedCookie] {
        guard let data = try? Data(contentsOf: jarURL) else { return [] }
        return (try? JSONDecoder().decode([UsageAPI.SavedCookie].self, from: data)) ?? []
    }

    static var hasSignIn: Bool { !loadJar().isEmpty }

    /// After signing in: keep only the cookies the Console itself would be sent.
    static func saveSignIn(completion: @escaping (Bool) -> Void) {
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            let jar = cookies.filter { cookie in
                let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
                return host == domain || host.hasSuffix("." + domain)
            }.map { UsageAPI.SavedCookie(name: $0.name, value: $0.value, domain: $0.domain) }
            guard !jar.isEmpty, let data = try? JSONEncoder().encode(jar) else { completion(false); return }
            do { try data.write(to: jarURL, options: .atomic) } catch { completion(false); return }
            // A live session: owner-only on disk, like the claude.ai one.
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: jarURL.path)
            completion(true)
        }
    }

    static func fetch(completion: @escaping (Result<UsageCredits, Failure>) -> Void) {
        let jar = loadJar()
        guard !jar.isEmpty else { completion(.failure(.signedOut)); return }
        get("/api/organizations", jar) { result in
            switch result {
            case .failure(let failure):
                completion(.failure(failure == .noAccess ? .signedOut : failure))
            case .success(let any):
                guard let list = any as? [[String: Any]] else { completion(.failure(.unavailable)); return }
                let preferred = jar.first { $0.name == "lastActiveOrg" }?.value
                guard let org = apiOrganizationID(list, preferred: preferred) else {
                    completion(.failure(.noOrganization)); return
                }
                get("/api/organizations/\(org)/prepaid/credits", jar) { result in
                    switch result {
                    case .failure(let failure): completion(.failure(failure))
                    case .success(let any):
                        guard let json = any as? [String: Any], let credits = parseAPICredits(json) else {
                            completion(.failure(.unavailable)); return
                        }
                        completion(.success(credits))
                    }
                }
            }
        }
    }

    private static func get(_ path: String, _ jar: [UsageAPI.SavedCookie],
                            completion: @escaping (Result<Any, Failure>) -> Void) {
        guard let url = URL(string: "https://" + host + path) else { completion(.failure(.unavailable)); return }
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        request.setValue(jar.map { "\($0.name)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        URLSession.shared.dataTask(with: request) { data, response, _ in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 { completion(.failure(.signedOut)); return }
            if status == 403 { completion(.failure(.noAccess)); return }
            guard status == 200, let data, let any = try? JSONSerialization.jsonObject(with: data) else {
                completion(.failure(.unavailable)); return
            }
            completion(.success(any))
        }.resume()
    }
}

extension UsageMonitor {
    /// The API Credits row: what's left, or what stands in the way. nil while the switch is off.
    var apiCreditsText: String? {
        guard settings.showAPICredits else { return nil }
        switch apiCreditsFailure {
        case .signedOut: return "Sign in"
        case .noAccess: return "No access"
        case .noOrganization: return "None"
        case .unavailable, nil: return apiCredits?.summary ?? (apiCreditsFailure == nil ? "…" : "Unavailable")
        }
    }

    /// Settings › API Credits switched on: read them, or ask to sign in the first time.
    func apiCreditsTurnedOn() {
        guard !APICreditsAPI.hasSignIn else { refreshAPICredits(force: true); return }
        apiCreditsFailure = .signedOut          // the row says "Sign in" if the window is closed without doing so
        openAPIConnectWindow()
    }

    func openAPIConnectWindow() {
        apiConnectController.onDone = { [weak self] in
            APICreditsAPI.saveSignIn { saved in
                DispatchQueue.main.async {
                    if saved { self?.refreshAPICredits(force: true) } else { self?.apiCreditsFailure = .signedOut }
                }
            }
        }
        apiConnectController.show()
    }

    /// Main thread. At most every five minutes: the balance moves slowly.
    func refreshAPICredits(force: Bool = false) {
        guard settings.showAPICredits else { return }
        if !force, let at = apiCreditsCheckedAt, Date().timeIntervalSince(at) < 300 { return }
        apiCreditsCheckedAt = Date()
        APICreditsAPI.fetch { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let credits):
                    self.apiCredits = credits
                    self.apiCreditsFailure = nil
                case .failure(let failure):
                    self.apiCreditsFailure = failure     // a passing fault keeps the last figure on show
                }
            }
        }
    }
}
