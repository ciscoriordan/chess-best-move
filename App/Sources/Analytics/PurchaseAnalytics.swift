import AdServices
import Foundation
import Security
import StoreKit

/// First-party purchase measurement. It never grants access, waits on the purchase path,
/// reads a photo, or sends chess positions. A missing endpoint leaves it inactive.
@MainActor
final class PurchaseAnalytics {
    static let shared = PurchaseAnalytics(endpoint: configuredEndpoint)

    static var configuredEndpoint: URL? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: "PurchaseAnalyticsURL") as? String,
              let url = URL(string: text), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        return url
    }

    struct Identity: Codable, Equatable {
        let token: UUID
        let secret: String
    }

    struct Pending: Codable, Equatable {
        let transactionID: String
        let signedDate: Date
        let signedTransaction: String
    }

    struct Outbox: Codable {
        var registered = false
        var pending: [String: Pending] = [:]
        var delivered: [String: Date] = [:]

        mutating func enqueue(_ item: Pending) {
            if let previous = delivered[item.transactionID], previous >= item.signedDate { return }
            if let previous = pending[item.transactionID], previous.signedDate >= item.signedDate { return }
            pending[item.transactionID] = item
        }

        mutating func acknowledge(_ item: Pending) {
            delivered[item.transactionID] = max(delivered[item.transactionID] ?? .distantPast, item.signedDate)
            if pending[item.transactionID] == item { pending.removeValue(forKey: item.transactionID) }
        }
    }

    private let endpoint: URL?
    private let vault: any MonetizationVault
    private let defaults: UserDefaults
    private var identity: Identity?
    private var running = false
    private var outbox: Outbox
    private let outboxKey = "purchaseAnalytics.outbox.v1"
    private let identityItem = MonetizationVaultItem(account: "purchaseAnalytics.identity.v1", synchronizable: false)
    private let session = URLSession(configuration: .ephemeral, delegate: AnalyticsNoRedirects(), delegateQueue: nil)

    init(endpoint: URL?, vault: any MonetizationVault = MonetizationKeychainVault(service: "com.motomatic.chessbestmove.analytics"), defaults: UserDefaults = .standard) {
        self.endpoint = endpoint
        self.vault = vault
        self.defaults = defaults
        self.outbox = defaults.data(forKey: outboxKey).flatMap { try? JSONDecoder().decode(Outbox.self, from: $0) } ?? Outbox()
    }

    /// Reuses a saved random identifier. A locked/unreadable Keychain never causes rotation.
    var accountToken: UUID? {
        guard endpoint != nil else { return nil }
        if let identity { return identity.token }
        do {
            if let data = try vault.data(for: identityItem) {
                identity = try JSONDecoder().decode(Identity.self, from: data)
            } else {
                var bytes = [UInt8](repeating: 0, count: 32)
                guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
                let created = Identity(token: UUID(), secret: Data(bytes).base64EncodedString())
                try vault.setData(JSONEncoder().encode(created), for: identityItem)
                identity = created
            }
            return identity?.token
        } catch { return nil }
    }

    func record(_ verification: VerificationResult<StoreKit.Transaction>) {
        guard endpoint != nil, case .verified(let transaction) = verification,
              transaction.environment == .production, transaction.appAccountToken != nil else { return }
        outbox.enqueue(Pending(transactionID: String(transaction.id), signedDate: transaction.signedDate,
                               signedTransaction: verification.jwsRepresentation))
        persist()
        start()
    }

    /// Called on launch and foreground. All work is independent of StoreService and analysis.
    func start() {
        guard endpoint != nil, AppLaunch.current.startsStore, !running, accountToken != nil else { return }
        running = true
        Task { [weak self] in
            guard let self else { return }
            defer { running = false }
            // Only production installs contact this production endpoint. TestFlight, App Review,
            // and local StoreKit tests keep using their existing purchase and access behavior.
            guard let verification = try? await AppTransaction.shared,
                  case .verified(let app) = verification, app.environment == .production else { return }
            for attempt in 0..<3 {
                if attempt > 0 { try? await Task.sleep(for: .seconds(attempt == 1 ? 5 : 15)) }
                if !outbox.registered, let identity {
                    do {
                        let attributionToken = try await Task.detached { try AAAttribution.attributionToken() }.value
                        let payload = ["accountToken": identity.token.uuidString.lowercased(), "installSecret": identity.secret,
                                       "signedAppTransaction": verification.jwsRepresentation, "attributionToken": attributionToken]
                        if try await post("v1/install", payload: payload) {
                            outbox.registered = true
                            persist()
                        }
                    } catch { /* An unavailable attribution result remains unknown and is retried. */ }
                }
                // Purchase events can arrive before attribution; the server joins them later.
                // Snapshot the queue so a newer refund arriving during upload is not removed.
                for item in outbox.pending.values.sorted(by: { $0.signedDate < $1.signedDate }) {
                    do {
                        if try await post("v1/transaction", payload: ["signedTransaction": item.signedTransaction]) {
                            outbox.acknowledge(item)
                            persist()
                        }
                    } catch { break }
                }
                if outbox.registered && outbox.pending.isEmpty { break }
            }
        }
    }

    private func persist() {
        // Only signed transaction versions are remembered after delivery, not their raw JWS.
        let cutoff = Date().addingTimeInterval(-730 * 24 * 60 * 60)
        outbox.delivered = outbox.delivered.filter { $0.value >= cutoff }
        if let data = try? JSONEncoder().encode(outbox) { defaults.set(data, forKey: outboxKey) }
    }

    private func post(_ path: String, payload: [String: String]) async throws -> Bool {
        guard let endpoint else { return false }
        var request = URLRequest(url: endpoint.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)
        let (_, response) = try await session.data(for: request)
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
}

/// Refuse redirects so an endpoint misconfiguration cannot forward signed purchase data.
private final class AnalyticsNoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
