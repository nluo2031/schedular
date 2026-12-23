import Foundation
import Observation
import Security
import PetCore

/// Pulls tasks from a Notion database into the Store (DESIGN.md §8b). One way only:
/// nothing is written back to Notion. Parsing and merging live in PetCore/NotionImport.
@Observable
@MainActor
final class NotionService {
    static let pollInterval: TimeInterval = 5 * 60
    private static let apiVersion = "2022-06-28"
    private static let keychainService = "PetScheduler.notion"
    private enum Keys { static let databaseID = "notion.databaseID" }

    private(set) var databaseID: String?
    /// "Imported 3 · 2:14 PM" or an error, for the UI.
    private(set) var status: String?
    private(set) var isSyncing = false
    var isConnected: Bool { databaseID != nil && token != nil }

    @ObservationIgnored private let store: Store
    @ObservationIgnored private var token: String?
    @ObservationIgnored private var timer: Timer?

    init(store: Store) {
        self.store = store
        databaseID = UserDefaults.standard.string(forKey: Keys.databaseID)
        token = Self.readToken()
    }

    /// Called at launch: syncs now and every 5 minutes, if connected.
    func start() {
        guard isConnected else { return }
        Task { await sync() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.sync() }
        }
    }

    /// Step 1 of setup: which databases can this key see? (Notion's search, databases only.)
    func findDatabases(token rawToken: String) async -> Result<[NotionImport.Database], NotionError> {
        let t = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .failure(NotionError(message: "Paste your Notion API key first.")) }
        do {
            let data = try await post("search", token: t,
                                      body: ["filter": ["property": "object", "value": "database"],
                                             "page_size": 100])
            let dbs = try NotionImport.parseSearch(data)
            guard !dbs.isEmpty else {
                return .failure(NotionError(message: "Your key works, but Notion isn't sharing any databases with it yet. Do step 2, then try again."))
            }
            return .success(dbs)
        } catch {
            return .failure(error as? NotionError ?? NotionError(message: "Couldn't reach Notion."))
        }
    }

    /// Returns an error message, or nil on success.
    func connect(token rawToken: String, databaseID id: String) async -> String? {
        let t = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        token = t; databaseID = id
        if let err = await sync() {
            token = nil; databaseID = nil
            return err
        }
        Self.saveToken(t)
        UserDefaults.standard.set(id, forKey: Keys.databaseID)
        start()
        return nil
    }

    func disconnect() {
        timer?.invalidate(); timer = nil
        token = nil; databaseID = nil; status = nil
        Self.deleteToken()
        UserDefaults.standard.removeObject(forKey: Keys.databaseID)
        // Imported tasks stay; they just stop updating.
    }

    /// Fetches the whole database and merges it. Returns an error message, or nil.
    @discardableResult
    func sync() async -> String? {
        guard let token, let databaseID, !isSyncing else { return nil }
        isSyncing = true
        defer { isSyncing = false }
        do {
            var rows: [NotionTask] = []
            var cursor: String?
            repeat {
                let page = try await fetchPage(databaseID: databaseID, token: token, cursor: cursor)
                rows += page.tasks
                cursor = page.nextCursor
            } while cursor != nil
            let s = store.applyNotion(rows)
            let time = Date().formatted(date: .omitted, time: .shortened)
            status = s.added > 0 ? "Imported \(s.added) new · \(time)" : "Up to date · \(time)"
            return nil
        } catch {
            let msg = (error as? NotionError)?.message ?? "Couldn't reach Notion."
            status = msg
            return msg
        }
    }

    struct NotionError: Error { let message: String }

    private func fetchPage(databaseID: String, token: String, cursor: String?)
        async throws -> (tasks: [NotionTask], nextCursor: String?) {
        var body: [String: Any] = ["page_size": 100]
        if let cursor { body["start_cursor"] = cursor }
        return try NotionImport.parseQuery(try await post("databases/\(databaseID)/query", token: token, body: body))
    }

    private func post(_ path: String, token: String, body: [String: Any]) async throws -> Data {
        var req = URLRequest(url: URL(string: "https://api.notion.com/v1/\(path)")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue(Self.apiVersion, forHTTPHeaderField: "Notion-Version")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: req) }
        catch { throw NotionError(message: "Couldn't reach Notion. Check your internet connection.") }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return data
        case 401: throw NotionError(message: "Notion rejected the API key. Check you copied all of it.")
        case 404: throw NotionError(message: "Notion can't see that database anymore. In Notion: ••• → Connections → add your integration.")
        case 429: throw NotionError(message: "Notion is rate-limiting; will retry.")
        case let code: throw NotionError(message: "Notion error \(code).")
        }
    }

    // MARK: - Keychain (generic password)

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService]
    }

    private static func readToken() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func saveToken(_ token: String) {
        deleteToken()
        var q = query
        q[kSecValueData as String] = Data(token.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }

    private static func deleteToken() {
        SecItemDelete(query as CFDictionary)
    }
}
