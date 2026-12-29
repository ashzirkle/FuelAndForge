import Foundation
import Security

/// Wrapper preventing accidental secret leakage into `print`, `String(describing:)`, or `os.Logger`.
public nonisolated struct RedactedSecret: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    private let rawValue: String

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    /// Call ONLY at the exact HTTP header injection site (`x-goog-api-key`).
    public func exposeForHeader() -> String { rawValue }

    /// Safe masked preview for Settings UI (e.g., "AIza••••••••a9F2").
    public var maskedPreview: String {
        guard rawValue.count > 8 else { return "••••••••" }
        return "\(rawValue.prefix(4))••••••••\(rawValue.suffix(4))"
    }

    public var description: String { "<REDACTED_SECRET>" }
    public var debugDescription: String { "<REDACTED_SECRET>" }
}

public nonisolated enum KeychainError: LocalizedError, Sendable, Equatable {
    case emptyValue
    case encodingFailed
    case unexpectedData
    case osStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .emptyValue: return "API key cannot be empty."
        case .encodingFailed: return "Failed to encode secret as UTF-8."
        case .unexpectedData: return "Unexpected Keychain data format."
        case .osStatus(let code): return "Keychain error (OSStatus \(code))."
        }
    }
}

public nonisolated struct KeychainHelper: Sendable {
    public static let defaultService = "com.zirkle.FuelAndForge.credentials"
    public static let geminiAPIKeyAccount = "gemini_api_key"

    public let service: String
    public let accessGroup: String?

    /// Default `accessGroup: nil` avoids `errSecMissingEntitlement (-34018)` on Free Personal Team builds.
    public init(service: String = defaultService, accessGroup: String? = nil) {
        self.service = service
        self.accessGroup = accessGroup
    }

    public func saveGeminiAPIKey(_ rawKey: String) throws {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw KeychainError.emptyValue }
        try save(trimmed, account: Self.geminiAPIKeyAccount)
    }

    public func loadGeminiAPIKey() throws -> RedactedSecret? {
        guard let value = try load(account: Self.geminiAPIKeyAccount) else { return nil }
        return RedactedSecret(value)
    }

    public func hasGeminiAPIKey() -> Bool {
        (try? load(account: Self.geminiAPIKeyAccount)) != nil
    }

    public func deleteGeminiAPIKey() throws {
        try delete(account: Self.geminiAPIKeyAccount)
    }

    public func save(_ secret: String, account: String) throws {
        guard let data = secret.data(using: .utf8) else {
            throw KeychainError.encodingFailed
        }

        let matchQuery = baseQuery(account: account)
        let updateAttributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]

        // Atomic upsert: attempt SecItemUpdate first to avoid delete-then-add race
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, updateAttributes as CFDictionary)
        if updateStatus == errSecSuccess { return }

        if updateStatus == errSecItemNotFound {
            var addQuery = matchQuery
            addQuery[kSecValueData] = data
            addQuery[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError.osStatus(addStatus)
            }
            return
        }

        throw KeychainError.osStatus(updateStatus)
    }

    public func load(account: String) throws -> String? {
        var query = baseQuery(account: account)
        query[kSecMatchLimit] = kSecMatchLimitOne
        query[kSecReturnData] = kCFBooleanTrue

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data,
                  let string = String(data: data, encoding: .utf8) else {
                throw KeychainError.unexpectedData
            }
            return string
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError.osStatus(status)
        }
    }

    public func delete(account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.osStatus(status)
        }
    }

    private func baseQuery(account: String) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecAttrSynchronizable: kCFBooleanFalse as Any
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup] = accessGroup
        }
        return query
    }
}
