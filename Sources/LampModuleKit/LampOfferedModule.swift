import Foundation

/// A module Lamp offers as a download instead of shipping it inside the app: a
/// translation, or a bundled dictionary's edition with pictures. The size and
/// hash are compiled in, so only the file Lamp published is ever taken for it.
public struct LampOfferedModule: Identifiable, Equatable, Sendable {
    /// The module's own ID, which its file installs under.
    public let id: String
    public let name: String
    public let abbreviation: String
    public let version: String
    public let url: URL
    /// In bytes.
    public let size: Int64
    /// Of the file as downloaded, in lowercase hex.
    public let sha256: String
    /// The App Store storefronts it isn't offered in, by the three-letter
    /// codes StoreKit gives.
    public let refusedStorefronts: Set<String>

    public init(
        id: String, name: String, abbreviation: String, version: String,
        url: URL, size: Int64, sha256: String, refusedStorefronts: Set<String>
    ) {
        self.id = id
        self.name = name
        self.abbreviation = abbreviation
        self.version = version
        self.url = url
        self.size = size
        self.sha256 = sha256
        self.refusedStorefronts = refusedStorefronts
    }

    /// Lamp does not offer the KJV in the UK.
    public static let kjv = LampOfferedModule(
        id: "KJV", name: "King James Version", abbreviation: "KJV", version: "3.1-1",
        url: URL(string: "https://www.lampbible.com/downloads/kjv/3.1-1/KJV.lamp")!,
        size: 10_123_056,
        sha256: "6d0dded5e7153c164162f551c7df64a29a0f1180785c79ce0a77c203de4111b0",
        refusedStorefronts: ["GBR", "IMN", "JEY", "GGY"]
    )

    public static let all = [kjv]

    /// Whether an app with a storefront may offer it. Anything but three
    /// capital letters, as StoreKit gives a country, is a storefront nobody
    /// knows, and an unknown one may not.
    /// An app without storefronts leaves the refusal to the server.
    public func isOffered(inStorefront countryCode: String?) -> Bool {
        guard let code = countryCode, code.utf8.count == 3,
              code.utf8.allSatisfy({ (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0) }) else { return false }
        return !refusedStorefronts.contains(code)
    }

    /// Whether any of these translations is this one, under either of its IDs.
    public func isHeld(among translationIDs: some Collection<String>) -> Bool {
        LampTranslationID.held(id, among: translationIDs) != nil
    }
}
