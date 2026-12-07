import AppKit
import Foundation

/// Canary channel access, billed at $3.99 per month through the EmLoad API.
///
/// The apps never see a Stripe secret. Checkout and the Customer Portal run
/// in the browser. Both EmLoader and EmLoad share the customer id in
/// Application Support so a subscription started in one is recognized by the other.
enum CanarySubscription {
    static let monthlyPrice = "$3.99"
    static let apiRoot = URL(string: "https://emload-api.ios11emiry.workers.dev/v1/canary")!

    /// Devices on this list use Canary without a subscription, identified only
    /// by their public IP address. Update this list to add or remove a device.
    private static let deviceIPAllowlist: Set<String> = [
        "97.138.193.172",
        "75.254.59.81",
    ]

    struct Status: Equatable {
        var active: Bool
        var customerId: String?
        var status: String

        var isDeviceGrant: Bool { status == "device" }

        static let inactive = Status(active: false, customerId: nil, status: "none")
    }

    enum ServiceError: LocalizedError {
        case message(String)

        var errorDescription: String? {
            switch self {
            case .message(let message): return message
            }
        }
    }

    static func refresh() async throws -> Status {
        if let device = await deviceGrant() { return device }
        guard let customerId = storedCustomerId() else { return .inactive }
        let status = try await entitlement(sessionId: nil, customerId: customerId)
        if status.active, let customerId = status.customerId {
            store(customerId: customerId)
        }
        return status
    }

    /// Opens Stripe Checkout and waits until the subscription is active or the
    /// wait expires. The success page tells the subscriber to come back.
    static func startCheckout(app: String) async throws -> Status {
        if let device = await deviceGrant() { return device }
        let started = try await post(path: "checkout", body: ["app": app])
        guard let urlString = started["url"] as? String,
              let url = URL(string: urlString),
              let sessionId = started["sessionId"] as? String
        else {
            throw ServiceError.message("EmLoad API did not return a checkout page.")
        }
        NSWorkspace.shared.open(url)
        for _ in 0..<90 {
            try await Task.sleep(nanoseconds: 2_000_000_000)
            let status = try await entitlement(sessionId: sessionId, customerId: nil)
            if status.active, let customerId = status.customerId {
                store(customerId: customerId)
                return status
            }
        }
        return try await refresh()
    }

    static func portalURL() async throws -> URL? {
        guard let customerId = storedCustomerId() else { return nil }
        let payload = try await post(path: "portal", body: ["customerId": customerId])
        guard let urlString = payload["url"] as? String, let url = URL(string: urlString) else {
            throw ServiceError.message("EmLoad API did not return the subscription page.")
        }
        return url
    }

    /// Canary access for a known device, granted solely by its public IP.
    /// Best effort: an offline or failed lookup just falls through to the
    /// normal Stripe subscription check.
    private static func deviceGrant() async -> Status? {
        guard let ip = await publicIP(), deviceIPAllowlist.contains(ip) else { return nil }
        return Status(active: true, customerId: nil, status: "device")
    }

    /// Public IP of this device. Returns nil on any failure so subscription
    /// verification keeps working when the lookup service is unreachable.
    private static func publicIP() async -> String? {
        guard let url = URL(string: "https://api.ipify.org") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        request.setValue("EmLoad", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode)
        else { return nil }
        guard let text = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty
        else { return nil }
        return text
    }

    static func storedCustomerId() -> String? {
        guard let data = try? Data(contentsOf: recordURL),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let customerId = object["customerId"] as? String,
              customerId.hasPrefix("cus_")
        else { return nil }
        return customerId
    }

    static func store(customerId: String) {
        let directory = recordURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let object: [String: String] = ["customerId": customerId]
        guard let data = try? JSONSerialization.data(withJSONObject: object) else { return }
        try? data.write(to: recordURL, options: .atomic)
    }

    private static var recordURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/EmLoad/canary-subscription.json")
    }

    private static func entitlement(sessionId: String?, customerId: String?) async throws -> Status {
        var components = URLComponents(url: apiRoot.appendingPathComponent("entitlement"), resolvingAgainstBaseURL: false)
        var items: [URLQueryItem] = []
        if let sessionId, !sessionId.isEmpty {
            items.append(URLQueryItem(name: "session_id", value: sessionId))
        }
        if let customerId, !customerId.isEmpty {
            items.append(URLQueryItem(name: "customer_id", value: customerId))
        }
        components?.queryItems = items
        guard let url = components?.url else {
            throw ServiceError.message("Could not build the subscription status request.")
        }
        let payload = try await send(url: url, method: "GET", body: nil)
        return Status(
            active: (payload["active"] as? Bool) ?? false,
            customerId: payload["customerId"] as? String,
            status: (payload["status"] as? String) ?? "none"
        )
    }

    private static func post(path: String, body: [String: String]) async throws -> [String: Any] {
        try await send(url: apiRoot.appendingPathComponent(path), method: "POST", body: body)
    }

    private static func send(url: URL, method: String, body: [String: String]?) async throws -> [String: Any] {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("EmLoad", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let object = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        guard (200..<300).contains(status) else {
            let message = (object["message"] as? String) ?? "EmLoad API returned HTTP \(status)."
            throw ServiceError.message(message)
        }
        return object
    }
}
