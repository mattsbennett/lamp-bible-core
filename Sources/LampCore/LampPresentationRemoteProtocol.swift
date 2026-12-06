#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// The shared, versioned contract used by a Lamp presenter and its remotes.
///
/// Messages are JSON wrapped in four-byte, big-endian length-prefixed frames.
/// Only the fresh pairing challenge uses the public frame codec; pairing proof
/// and session traffic use authenticated encryption. Both codecs keep framing
/// independent from Network.framework and make fragmented or coalesced TCP
/// reads deterministic on every platform.
public enum LampPresentationRemoteProtocol {
    public static let currentVersion = 2
    public static let bonjourServiceType = "_lamp-present._tcp"
    public static let maximumFrameLength = 4 * 1_024 * 1_024
}

public struct LampPresentationRemoteMessage: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case hello
        case pair
        case accepted
        case rejected
        case command
        case state
        case ping
        case pong
    }

    public var protocolVersion: Int
    public var kind: Kind
    public var clientName: String?
    public var pairingCode: String?
    public var pairingChallenge: String?
    public var command: LampPresentationRemoteCommand?
    public var state: LampPresentationRemoteState?
    public var errorMessage: String?
    /// A code of this device's own, minted by the presenter when it first
    /// pairs so the device is not asked for the QR code again.
    ///
    /// Only ever sent inside `accepted`, which is already sealed under the
    /// session code, so it is never in the clear. A device sends it back as
    /// `pairingCode` on a later connection.
    ///
    /// It is that device's key for every session it ever has, so this
    /// channel has no forward secrecy: someone who later obtained a code
    /// could read recordings of that remote's past sessions. For moving
    /// between slides that is a fair trade for not pairing every time. It
    /// would not be one for anything worth recording, so this channel should
    /// not be reused for anything else without changing that.
    public var deviceCode: String?
    /// The presenter's long-lived secret, shared with every device it has
    /// paired so that a returning device can recognise it. Also only ever
    /// sent inside `accepted`.
    public var presenterSecret: String?
    /// Lets a device that has paired before recognise this presenter without
    /// the presenter broadcasting anything that stays the same between
    /// connections. Carried on the public challenge; see
    /// `LampPresentationRemotePairing.presenterHint(secret:challenge:)`.
    public var presenterHint: String?

    public init(
        protocolVersion: Int = LampPresentationRemoteProtocol.currentVersion,
        kind: Kind,
        clientName: String? = nil,
        pairingCode: String? = nil,
        pairingChallenge: String? = nil,
        command: LampPresentationRemoteCommand? = nil,
        state: LampPresentationRemoteState? = nil,
        errorMessage: String? = nil,
        deviceCode: String? = nil,
        presenterSecret: String? = nil,
        presenterHint: String? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.kind = kind
        self.clientName = clientName
        self.pairingCode = pairingCode
        self.pairingChallenge = pairingChallenge
        self.command = command
        self.state = state
        self.errorMessage = errorMessage
        self.deviceCode = deviceCode
        self.presenterSecret = presenterSecret
        self.presenterHint = presenterHint
    }

    public static func hello(
        clientName: String? = nil,
        pairingChallenge: String? = nil,
        presenterHint: String? = nil
    ) -> Self {
        .init(
            kind: .hello,
            clientName: clientName,
            pairingChallenge: pairingChallenge,
            presenterHint: presenterHint
        )
    }

    public static func pair(code: String, challenge: String) -> Self {
        .init(kind: .pair, pairingCode: code, pairingChallenge: challenge)
    }

    public static func accepted(
        deviceCode: String? = nil,
        presenterSecret: String? = nil
    ) -> Self {
        .init(kind: .accepted, deviceCode: deviceCode, presenterSecret: presenterSecret)
    }

    public static func rejected(_ message: String) -> Self {
        .init(kind: .rejected, errorMessage: message)
    }

    public static func command(_ command: LampPresentationRemoteCommand) -> Self {
        .init(kind: .command, command: command)
    }

    public static func state(_ state: LampPresentationRemoteState) -> Self {
        .init(kind: .state, state: state)
    }
}

public struct LampPresentationRemoteCommand: Codable, Equatable, Sendable {
    public enum Action: String, Codable, CaseIterable, Sendable {
        case next
        case previous
        case first
        case last
        case goTo = "go-to"
        case toggleBlackout = "toggle-blackout"
        case showBlackout = "show-blackout"
        case hideBlackout = "hide-blackout"
        case toggleNotes = "toggle-notes"
        /// Plays or pauses the clip on the slide shown, without moving.
        case toggleClip = "toggle-clip"
    }

    public var action: Action
    public var slideIndex: Int?

    public init(action: Action, slideIndex: Int? = nil) {
        self.action = action
        self.slideIndex = slideIndex
    }
}

public struct LampPresentationRemoteSlideReference: Codable, Equatable, Identifiable, Sendable {
    public var index: Int
    public var id: String
    public var title: String

    public init(index: Int, id: String, title: String) {
        self.index = index
        self.id = id
        self.title = title
    }
}

public struct LampPresentationRemoteState: Codable, Equatable, Sendable {
    public var deckID: String
    public var deckTitle: String
    public var aspectRatio: LampPresentationAspectRatio
    public var theme: LampPresentationTheme
    public var currentSlideIndex: Int
    public var slideCount: Int
    public var slideReferences: [LampPresentationRemoteSlideReference]
    public var currentSlide: LampPresentationSlide?
    public var nextSlide: LampPresentationSlide?
    public var elapsedSeconds: Int
    public var isBlackout: Bool
    public var canGoPrevious: Bool
    public var canGoNext: Bool
    /// How far the current slide's reveal has gone, so the remote shows what
    /// the room sees (`LampPresentationSlideCanvas.revealed(atStep:)`). Nil
    /// from a presenter that does not reveal, which shows the whole slide.
    public var currentRevealStep: Int?
    /// An arranged current slide (record 0058), for a remote that draws
    /// composition; `currentSlide` is then its layout projection, for one
    /// that doesn't. See `sent(_:at:)`. Nil for any other slide.
    public var composedSlide: LampPresentationSlide?
    /// The next slide, arranged, as `composedSlide` is the current.
    public var composedNextSlide: LampPresentationSlide?
    /// The arranged current slide's own reveal step, beside
    /// `currentRevealStep`, which is its projection's.
    public var composedRevealStep: Int?
    /// Whether the presenter has paused the current slide's clip; nil from a
    /// presenter that does not play clips.
    public var isClipPaused: Bool?

    public init(
        deckID: String,
        deckTitle: String,
        aspectRatio: LampPresentationAspectRatio,
        theme: LampPresentationTheme,
        currentSlideIndex: Int,
        slideCount: Int,
        slideReferences: [LampPresentationRemoteSlideReference],
        currentSlide: LampPresentationSlide?,
        nextSlide: LampPresentationSlide?,
        elapsedSeconds: Int,
        isBlackout: Bool,
        canGoPrevious: Bool,
        canGoNext: Bool,
        currentRevealStep: Int? = nil,
        composedSlide: LampPresentationSlide? = nil,
        composedNextSlide: LampPresentationSlide? = nil,
        composedRevealStep: Int? = nil,
        isClipPaused: Bool? = nil
    ) {
        self.deckID = deckID
        self.deckTitle = deckTitle
        self.aspectRatio = aspectRatio
        self.theme = theme
        self.currentSlideIndex = currentSlideIndex
        self.slideCount = slideCount
        self.slideReferences = slideReferences
        self.currentSlide = currentSlide
        self.nextSlide = nextSlide
        self.elapsedSeconds = elapsedSeconds
        self.isBlackout = isBlackout
        self.canGoPrevious = canGoPrevious
        self.canGoNext = canGoNext
        self.currentRevealStep = currentRevealStep
        self.composedSlide = composedSlide
        self.composedNextSlide = composedNextSlide
        self.composedRevealStep = composedRevealStep
        self.isClipPaused = isClipPaused
    }

    /// The slide a remote that draws composition shows: the arranged one
    /// where there is one, else the one sent; and the next likewise, and
    /// the step the shown slide is at.
    public var shownSlide: LampPresentationSlide? { composedSlide ?? currentSlide }
    public var shownNextSlide: LampPresentationSlide? { composedNextSlide ?? nextSlide }
    public var shownRevealStep: Int? { composedSlide == nil ? currentRevealStep : composedRevealStep }

    /// What a presenter sends a remote of the slide `slide`, at `step`.
    ///
    /// A shipped remote draws `currentSlide` by its layout and reads
    /// `currentRevealStep` against that layout's plan, and shows its clip's
    /// controls once its own plan says the clip plays. So an arranged slide
    /// is sent as its `layoutProjection`, whose picture and clip are the
    /// Mac's; at `step` where the two reveal alike, and otherwise whole, at
    /// the step its clip plays once the Mac's does. The arranged slide and
    /// its own step go beside it, for a remote that draws composition.
    ///
    /// A comparison goes as its `comparisonProjection`, its marks written in
    /// as emphasis, both ways: a remote that knows no `compare`, or no bound
    /// on a column, would mark it its own way (record 0105).
    ///
    /// A design that drew frames goes with no picture in `slide`, and one
    /// that drew none with its still alone, playing nothing
    /// (`designStillForOlderLamps`, record 0127): a shipped remote would lay
    /// its layout's words over cards drawn for the frames, or play what the
    /// room never sees. The reveal is compared, and the step worked out,
    /// from that projection as a remote that doesn't know designs reads it,
    /// with no design, on a slide with a composition or without one (Codex,
    /// round 3 on item 8). Wherever the projection differs from the slide,
    /// arranged or not, the slide itself goes beside it at `step`, so a
    /// remote that draws composition and designs reads the design and
    /// reveals as the room does (Codex, round 4 on item 8).
    public static func sent(
        _ slide: LampPresentationSlide?, at step: Int
    ) -> (slide: LampPresentationSlide?, step: Int, composed: LampPresentationSlide?, composedStep: Int?) {
        guard let slide = slide?.comparisonProjection else { return (nil, step, nil, nil) }
        var projected = legacyProjection(of: slide)
        let sentStep = olderRemotesStep(&projected, showing: slide, at: step)
        // The slide itself, at the room's step, goes beside wherever the
        // older remote's differs: an arranged slide, and a design's without
        // one, whose projection leaves out what the room sees, or reveals
        // it otherwise (record 0127; Codex, round 4 on item 8).
        let composed = slide.composedPlan != nil || projected != slide ? slide : nil
        return (projected, sentStep, composed, composed.map { _ in step })
    }

    /// The step a remote that doesn't know designs is sent with `projected`
    /// while the room shows `slide` at `step`, read as that remote reads
    /// it, with no design: `step` where the two reveal alike; else
    /// `projected` whole, at its last step once the room's clip plays and
    /// its first before.
    static func olderRemotesStep(
        _ projected: inout LampPresentationSlide, showing slide: LampPresentationSlide, at step: Int
    ) -> Int {
        if designFree(projected).revealPlan == slide.revealPlan { return step }
        projected.reveal = nil
        projected.revealsEmphasis = nil
        let playing = slide.playedClip.map { slide.revealPlan.isPlaying($0, atStep: step) } ?? false
        return playing ? designFree(projected).revealPlan.stepCount : 0
    }

    /// `slide` as a remote that doesn't know designs reads it: with none.
    static func designFree(_ slide: LampPresentationSlide) -> LampPresentationSlide {
        var slide = slide
        slide.design = nil
        return slide
    }

    /// What a remote is sent of the next slide, for its "Up Next": as the
    /// current slide is sent, a remote that draws only layouts the same
    /// projection (`legacyProjection(of:)`), and beside it the slide itself
    /// wherever it is arranged or the projection differs, each a
    /// comparison's with its marks written in
    /// (record 0105). The two can't drift: a design's still is sent to both
    /// alike (Codex, rounds 1 and 2 on item 8).
    public static func sentNext(_ slide: LampPresentationSlide?) -> (slide: LampPresentationSlide?, composed: LampPresentationSlide?) {
        guard let next = slide?.comparisonProjection else { return (nil, nil) }
        let projected = legacyProjection(of: next)
        return (projected, next.composedPlan != nil || projected != next ? next : nil)
    }

    /// `slide`, a comparison already projected, as a remote that draws only
    /// layouts draws it: its `layoutProjection`, a design's still as an
    /// older Lamp is to draw it (`designStillForOlderLamps`, record 0127).
    static func legacyProjection(of slide: LampPresentationSlide) -> LampPresentationSlide {
        slide.layoutProjection.designStillForOlderLamps
    }
}

public enum LampPresentationRemoteFrameError: Error, Equatable, Sendable {
    case frameTooLarge(Int)
    case invalidMessage
}

public enum LampPresentationRemoteFrameCodec {
    public static func encode(
        _ message: LampPresentationRemoteMessage,
        encoder: JSONEncoder = JSONEncoder()
    ) throws -> Data {
        encoder.outputFormatting.insert(.sortedKeys)
        let payload = try encoder.encode(message)
        guard payload.count <= LampPresentationRemoteProtocol.maximumFrameLength else {
            throw LampPresentationRemoteFrameError.frameTooLarge(payload.count)
        }

        let length = UInt32(payload.count)
        let header = Data([
            UInt8((length >> 24) & 0xff),
            UInt8((length >> 16) & 0xff),
            UInt8((length >> 8) & 0xff),
            UInt8(length & 0xff),
        ])
        return header + payload
    }

    /// Removes and decodes every complete frame, leaving a partial frame in
    /// `buffer` for the next transport read.
    public static func decodeFrames(
        from buffer: inout Data,
        decoder: JSONDecoder = JSONDecoder()
    ) throws -> [LampPresentationRemoteMessage] {
        var messages: [LampPresentationRemoteMessage] = []

        while buffer.count >= 4 {
            let bytes = buffer.prefix(4)
            let frameLength = bytes.reduce(0) { ($0 << 8) | Int($1) }
            guard frameLength <= LampPresentationRemoteProtocol.maximumFrameLength else {
                throw LampPresentationRemoteFrameError.frameTooLarge(frameLength)
            }
            guard buffer.count >= frameLength + 4 else { break }

            let payload = Data(buffer.dropFirst(4).prefix(frameLength))
            buffer.removeFirst(frameLength + 4)
            guard let message = try? decoder.decode(LampPresentationRemoteMessage.self, from: payload) else {
                throw LampPresentationRemoteFrameError.invalidMessage
            }
            messages.append(message)
        }

        return messages
    }
}

/// Session-scoped pairing material suitable for QR transfer or manual entry.
///
/// The alphabet excludes commonly confused characters while preserving five
/// bits of entropy per character. A 16-character code therefore carries 80
/// bits of random key material.
public enum LampPresentationRemotePairing {
    public static let codeLength = 16
    public static let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    public static func generateCode() -> String {
        String((0..<codeLength).compactMap { _ in alphabet.randomElement() })
    }

    public static func sanitizedCode(_ code: String) -> String {
        let allowed = Set(alphabet)
        return String(
            code.uppercased()
                .filter { allowed.contains($0) }
                .prefix(codeLength)
        )
    }

    public static func normalizedCode(_ code: String) -> String? {
        let sanitized = sanitizedCode(code)
        return sanitized.count == codeLength ? sanitized : nil
    }

    public static func displayCode(_ code: String) -> String {
        let sanitized = sanitizedCode(code)
        return stride(from: 0, to: sanitized.count, by: 4)
            .map { offset in
                let start = sanitized.index(sanitized.startIndex, offsetBy: offset)
                let end = sanitized.index(start, offsetBy: min(4, sanitized.distance(from: start, to: sanitized.endIndex)))
                return String(sanitized[start..<end])
            }
            .joined(separator: "–")
    }

    public static func qrPayload(for code: String) -> String? {
        guard let code = normalizedCode(code) else { return nil }
        var components = URLComponents()
        components.scheme = "lampbible"
        components.host = "presentation-remote"
        components.queryItems = [
            URLQueryItem(name: "v", value: String(LampPresentationRemoteProtocol.currentVersion)),
            URLQueryItem(name: "code", value: code),
        ]
        return components.url?.absoluteString
    }

    public static func code(fromQRPayload payload: String) -> String? {
        guard let components = URLComponents(string: payload),
              components.scheme?.lowercased() == "lampbible",
              components.host?.lowercased() == "presentation-remote",
              components.queryItems?.first(where: { $0.name == "v" })?.value
                == String(LampPresentationRemoteProtocol.currentVersion),
              let code = components.queryItems?.first(where: { $0.name == "code" })?.value else {
            return nil
        }
        return normalizedCode(code)
    }

    public static func generateChallenge(byteCount: Int = 24) -> String {
        let bytes = (0..<max(16, byteCount)).map { _ in UInt8.random(in: .min ... .max) }
        return Data(bytes).base64EncodedString()
    }

    /// A presenter's long-lived secret, 32 random bytes.
    ///
    /// It identifies the presenter to the devices it has paired and nothing
    /// else: it is never a key for traffic, and knowing it does not let
    /// anyone connect. It belongs in the presenter's keychain, never in the
    /// library — a synced file of pairing material would hand every remote's
    /// key to the sync server.
    public static func generatePresenterSecret(byteCount: Int = 32) -> String {
        Data((0..<max(16, byteCount)).map { _ in UInt8.random(in: .min ... .max) })
            .base64EncodedString()
    }

    /// What a presenter puts on its public challenge so that a device it has
    /// paired can tell which saved code to offer.
    ///
    /// It is an HMAC over the challenge, which is fresh for every connection,
    /// so the hint is different every time: someone watching the network sees
    /// no value that would let them say "that is the same Mac as yesterday".
    /// A device that holds the secret recomputes it; a device that does not
    /// learns nothing, because the secret cannot be recovered from the hint.
    ///
    /// **Matching a hint is recognition, not authentication.** It only
    /// decides which code to try. What proves a device may connect is still
    /// the pairing proof, sealed under that code and bound to this same fresh
    /// challenge.
    public static func presenterHint(secret: String, challenge: String) -> String? {
        guard let key = presenterKey(secret), !challenge.isEmpty else { return nil }
        let code = HMAC<SHA256>.authenticationCode(
            for: Data(challenge.utf8),
            using: key
        )
        return Data(code).base64EncodedString()
    }

    /// Whether `hint` is the one this secret makes for this challenge.
    ///
    /// Compared through CryptoKit, which takes the same time whether or not
    /// it matches, so the comparison itself says nothing about the secret.
    public static func presenterMatches(
        secret: String,
        hint: String,
        challenge: String
    ) -> Bool {
        guard let key = presenterKey(secret),
              !challenge.isEmpty,
              let offered = Data(base64Encoded: hint)
        else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(
            offered,
            authenticating: Data(challenge.utf8),
            using: key
        )
    }

    private static func presenterKey(_ secret: String) -> SymmetricKey? {
        guard let data = Data(base64Encoded: secret), data.count >= 16 else { return nil }
        return SymmetricKey(data: data)
    }
}

/// A device a presenter has paired and will recognise again.
///
/// `deviceCode` is that device's key for every frame it sends, so this record
/// is as sensitive as a password: it belongs in the presenter's keychain, and
/// never in the library, which syncs.
public struct LampPresentationTrustedRemote: Codable, Equatable, Sendable, Identifiable {
    /// The code minted for this device, which is also its frame key.
    public var deviceCode: String
    /// What the device called itself when it paired, to be shown in a list
    /// someone forgets a remote from. Chosen by the device, so it is a label,
    /// never something to decide anything by.
    public var clientName: String?
    public var pairedAt: Date

    public var id: String { deviceCode }

    public init(deviceCode: String, clientName: String? = nil, pairedAt: Date = Date()) {
        self.deviceCode = deviceCode
        self.clientName = clientName
        self.pairedAt = pairedAt
    }
}

public enum LampPresentationRemoteSecureFrameError: Error, Equatable, Sendable {
    case invalidPairingCode
    case frameTooLarge(Int)
    case authenticationFailed
    case invalidMessage
}

/// Authenticated encryption for post-discovery pairing and presenter traffic.
///
/// Bonjour remains discovery-only. Knowledge of the session's 80-bit pairing
/// code is required to authenticate and decrypt each ChaCha20-Poly1305 frame.
public enum LampPresentationRemoteSecureFrameCodec {
    private static let authenticationContext = Data("lamp-presentation-remote-v2".utf8)
    private static let maximumEncryptedFrameLength =
        LampPresentationRemoteProtocol.maximumFrameLength + 128

    public static func encode(
        _ message: LampPresentationRemoteMessage,
        pairingCode: String,
        encoder: JSONEncoder = JSONEncoder()
    ) throws -> Data {
        let key = try key(for: pairingCode)
        encoder.outputFormatting.insert(.sortedKeys)
        let payload = try encoder.encode(message)
        guard payload.count <= LampPresentationRemoteProtocol.maximumFrameLength else {
            throw LampPresentationRemoteSecureFrameError.frameTooLarge(payload.count)
        }

        let sealed = try ChaChaPoly.seal(
            payload,
            using: key,
            authenticating: authenticationContext
        )
        let encrypted = sealed.combined
        guard encrypted.count <= maximumEncryptedFrameLength else {
            throw LampPresentationRemoteSecureFrameError.frameTooLarge(encrypted.count)
        }
        return frame(encrypted)
    }

    public static func decodeFrames(
        from buffer: inout Data,
        pairingCode: String,
        decoder: JSONDecoder = JSONDecoder()
    ) throws -> [LampPresentationRemoteMessage] {
        let key = try key(for: pairingCode)
        var messages: [LampPresentationRemoteMessage] = []

        while buffer.count >= 4 {
            let frameLength = buffer.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            guard frameLength <= maximumEncryptedFrameLength else {
                throw LampPresentationRemoteSecureFrameError.frameTooLarge(frameLength)
            }
            guard buffer.count >= frameLength + 4 else { break }

            let encrypted = Data(buffer.dropFirst(4).prefix(frameLength))
            buffer.removeFirst(frameLength + 4)
            let payload: Data
            do {
                let sealed = try ChaChaPoly.SealedBox(combined: encrypted)
                payload = try ChaChaPoly.open(
                    sealed,
                    using: key,
                    authenticating: authenticationContext
                )
            } catch {
                throw LampPresentationRemoteSecureFrameError.authenticationFailed
            }

            guard let message = try? decoder.decode(LampPresentationRemoteMessage.self, from: payload) else {
                throw LampPresentationRemoteSecureFrameError.invalidMessage
            }
            messages.append(message)
        }

        return messages
    }

    private static func key(for pairingCode: String) throws -> SymmetricKey {
        guard let code = LampPresentationRemotePairing.normalizedCode(pairingCode) else {
            throw LampPresentationRemoteSecureFrameError.invalidPairingCode
        }
        let material = Data("lamp-presentation-remote-key-v2:\(code)".utf8)
        return SymmetricKey(data: SHA256.hash(data: material))
    }

    private static func frame(_ payload: Data) -> Data {
        let length = UInt32(payload.count)
        return Data([
            UInt8((length >> 24) & 0xff),
            UInt8((length >> 16) & 0xff),
            UInt8((length >> 8) & 0xff),
            UInt8(length & 0xff),
        ]) + payload
    }
}
