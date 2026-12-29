import Foundation

public nonisolated struct ProvisioningProfileStatus: Sendable, Equatable {
    public let creationDate: Date
    public let expirationDate: Date
    public let isShortLivedPersonalTeam: Bool
    public let daysRemaining: Int

    public var shouldShowExpiryWarning: Bool {
        isShortLivedPersonalTeam && daysRemaining <= 2
    }
}

public nonisolated enum MobileProvisionParser {
    /// Inspects `embedded.mobileprovision` (present on physical iOS device builds; absent on Simulator)
    /// to detect 7-day Free Personal Team builds and warn on Day 5–6 before expiration.
    public static func currentProfileStatus(
        bundle: Bundle = .main,
        now: Date = Date()
    ) -> ProvisioningProfileStatus? {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let rawData = try? Data(contentsOf: url) else {
            return nil
        }
        return parse(profileData: rawData, now: now)
    }

    public static func parse(profileData: Data, now: Date = Date()) -> ProvisioningProfileStatus? {
        guard let startRange = profileData.range(of: Data("<plist".utf8)),
              let endRange = profileData.range(of: Data("</plist>".utf8)),
              startRange.lowerBound < endRange.upperBound else {
            return nil
        }
        let plistData = profileData[startRange.lowerBound..<endRange.upperBound]

        struct ProfilePlist: Decodable {
            let CreationDate: Date
            let ExpirationDate: Date
        }

        guard let decoded = try? PropertyListDecoder().decode(ProfilePlist.self, from: plistData) else {
            return nil
        }

        let totalLifetimeDays = decoded.ExpirationDate.timeIntervalSince(decoded.CreationDate) / 86_400.0
        let isPersonalTeam = totalLifetimeDays <= 8.5 // Free Personal Team profiles expire in 7 days
        let remainingSeconds = decoded.ExpirationDate.timeIntervalSince(now)
        let daysRemaining = max(0, Int(ceil(remainingSeconds / 86_400.0)))

        return ProvisioningProfileStatus(
            creationDate: decoded.CreationDate,
            expirationDate: decoded.ExpirationDate,
            isShortLivedPersonalTeam: isPersonalTeam,
            daysRemaining: daysRemaining
        )
    }
}
