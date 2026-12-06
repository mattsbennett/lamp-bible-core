#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import Testing
@testable import LampCore

/// The remotes' cryptography from fixed inputs, pinned to the bytes
/// CryptoKit gives on the Mac. A device built on swift-crypto must give the
/// same, or it could not pair with a Mac: X25519, the HMAC and HKDF of the
/// agent handshake, and ChaCha20-Poly1305, including frames a Mac sealed.
struct LampRemoteCryptoVectorTests {
    /// The two private keys of RFC 7748's X25519 example (section 6.1).
    static let hostPrivateKey = "77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a"
    static let devicePrivateKey = "5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb"

    static let hostNonce = Data(repeating: 0x11, count: 32)
    static let deviceNonce = Data(repeating: 0x22, count: 32)
    static let credential = SymmetricKey(data: Data(0..<32))

    @Test func x25519AgreesWithTheRFC() throws {
        let host = try Self.key(Self.hostPrivateKey)
        let device = try Self.key(Self.devicePrivateKey)
        #expect(Self.hex(host.publicKey.rawRepresentation)
            == "8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a")
        #expect(Self.hex(device.publicKey.rawRepresentation)
            == "de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f")
        let shared = try host.sharedSecretFromKeyAgreement(with: device.publicKey)
        let sharedBack = try device.sharedSecretFromKeyAgreement(with: host.publicKey)
        #expect(Self.hex(shared) == "4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742")
        #expect(Self.hex(sharedBack) == Self.hex(shared))
    }

    /// The transcript hash, the salt's HMAC, HKDF's three keys and the proof,
    /// as the agent handshake makes them.
    @Test func theAgentHandshakeDerivesTheSameKeys() throws {
        let keys = try Self.handshakeKeys()
        #expect(Self.hex(keys.transcript) == "c8de2bb4e71e83d5fdaf34f93e18d88c041f9cbb2705642a5184f47b9218f659")
        #expect(Self.hex(keys.keys.deviceToHost) == "1f5bdcbd90683b816cfa43c55c2418b97d7410eab6b8d96e0b9cbc51caddfdcf")
        #expect(Self.hex(keys.keys.hostToDevice) == "c5e4110927149e6664c5ab4d404ed7e15508c4aa28e34aad7645b9ad6a564b80")
        #expect(Self.hex(keys.keys.confirm) == "0e09bbde39db557c3ce86db60669a0ef0833ade64a4a27cb06bad01d2e2fca90")
        let proof = HMAC<SHA256>.authenticationCode(for: keys.transcript, using: keys.keys.confirm)
        #expect(Self.hex(Data(proof)) == "4435e80f8631dea90b2b458979079c7e68ca55d5d866da2acbb3d7ded0bd923a")
    }

    /// ChaCha20-Poly1305 under a handshake key, with the counter nonce and
    /// associated data the agent channel uses.
    @Test func chaChaPolySealsToTheSameBytes() throws {
        let keys = try Self.handshakeKeys().keys
        let nonce = try ChaChaPoly.Nonce(data: Data(count: 4) + Data([0, 0, 0, 0, 0, 0, 0, 7]))
        let sealed = try ChaChaPoly.seal(
            Data("In the beginning".utf8), using: keys.deviceToHost, nonce: nonce,
            authenticating: Data("lamp-agent-remote-v1 frame".utf8)
        )
        #expect(Self.hex(sealed.ciphertext + sealed.tag) == "3d0c9e0edeef4cdf23cbde1ba8202c09f90cd947686f35d0a8ed20410eecb0a5")
    }

    /// The first frame a Mac's channel sealed under the handshake's device
    /// key opens on this platform to the message it carried.
    @Test func anAgentFrameAMacSealedOpens() throws {
        let keys = try Self.handshakeKeys().keys
        let host = LampAgentRemoteSecureChannel(sendKey: keys.hostToDevice, receiveKey: keys.deviceToHost)
        var frame = try Self.data("0000001f26b6284e4496012df3560249261ad50247a6a29c4e1657d8458a7d6dd0da21")
        #expect(try host.open(from: &frame) == [LampAgentRemoteMessage(kind: .pong)])
        #expect(frame.isEmpty)
    }

    /// A frame a Mac sealed for the presentation remote, under a pairing
    /// code's key and a nonce of the Mac's choosing, opens here.
    @Test func aPresentationFrameAMacSealedOpens() throws {
        let code = "ABCDEFGHJKLMNPQR"
        var frame = try Self.data(
            "0000003f2c89b64855a67cc41bb524065f2765cddfd3a80ebc9e91dd371308a4349f3893e03886ad310dae017c303a79917ce1049e53286950198cd5085a0fdb9d9c20"
        )
        let messages = try LampPresentationRemoteSecureFrameCodec.decodeFrames(from: &frame, pairingCode: code)
        #expect(messages == [LampPresentationRemoteMessage(kind: .ping)])
        #expect(frame.isEmpty)
    }

    private static func handshakeKeys() throws -> (transcript: Data, keys: LampAgentRemoteHandshake.Keys) {
        let host = try key(hostPrivateKey)
        let device = try key(devicePrivateKey)
        let transcript = LampAgentRemoteHandshake.transcriptHash(
            hostKey: host.publicKey.rawRepresentation, hostNonce: hostNonce,
            clientKey: device.publicKey.rawRepresentation, clientNonce: deviceNonce
        )
        let shared = try device.sharedSecretFromKeyAgreement(with: host.publicKey)
        return (transcript, LampAgentRemoteHandshake.derive(shared: shared, credential: credential, transcript: transcript))
    }

    private static func key(_ hex: String) throws -> Curve25519.KeyAgreement.PrivateKey {
        try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data(hex))
    }

    private static func data(_ hex: String) throws -> Data {
        var bytes = Data()
        var digits = hex.makeIterator()
        while let high = digits.next() {
            guard let low = digits.next(), let byte = UInt8(String([high, low]), radix: 16) else {
                throw CocoaError(.coderInvalidValue)
            }
            bytes.append(byte)
        }
        return bytes
    }

    private static func hex(_ bytes: some ContiguousBytes) -> String {
        bytes.withUnsafeBytes { $0.map { String(format: "%02x", $0) }.joined() }
    }
}
