import Foundation
import CryptoKit

/// `swap-guard fleet restart <mac> --check`: whether a Mac may be restarted from here,
/// and what to know first.
public struct RestartCheck: Decodable, Equatable, Sendable {
    public let host: String
    public let ok: Bool
    @Lenient public var error: String?
    @Lenient public var detail: String?
    @Lenient public var user: String?
    @Lenient public var filevault: Bool?
    @Lenient public var onBattery: Bool?
    @Lenient public var busy: Int?
    /// The SSH key it answers with: which Mac this really is, whatever its name leads to.
    @Lenient public var hostKey: String?
    /// Stands for what was checked; the restart refuses when it no longer holds.
    @Lenient public var approval: String?
    /// Another Mac that answers: the way in when this one doesn't come back.
    @Lenient public var backup: String?
    /// What the user must confirm first (`fleet restart-ask`), as a checkbox.
    @Lenient public var ask: String?

    public init(host: String, ok: Bool, error: String? = nil, detail: String? = nil, user: String? = nil, filevault: Bool? = nil,
                onBattery: Bool? = nil, busy: Int? = nil, backup: String? = nil, ask: String? = nil,
                hostKey: String? = nil, approval: String? = nil) {
        self.hostKey = hostKey; self.approval = approval
        self.host = host; self.ok = ok; self.error = error; self.detail = detail; self.user = user; self.filevault = filevault
        self.onBattery = onBattery; self.busy = busy; self.backup = backup; self.ask = ask
    }

    public static func decode(_ d: Data) -> RestartCheck? { try? JSONDecoder().decode(RestartCheck.self, from: d) }

    /// What a saved password is tied to: the user on the Mac with this key. Nil when the
    /// check didn't say (then none is saved or opened).
    public var identity: String? {
        guard let user, !user.isEmpty, let hostKey, !hostKey.isEmpty else { return nil }
        return "\(user)|\(hostKey)"
    }

    /// What to know before saying yes, the most important first.
    public var warnings: [String] {
        var w: [String] = []
        if let b = busy, b > 0 { w.append("\(b) Claude session\(b == 1 ? " is" : "s are") working there and will stop.") }
        if onBattery == true { w.append("It runs on battery.") }
        if backup == nil { w.append("No other Mac answers, so there is no way in if it doesn't come back.") }
        return w
    }

    public static func == (a: RestartCheck, b: RestartCheck) -> Bool {
        a.host == b.host && a.ok == b.ok && a.error == b.error && a.detail == b.detail && a.ask == b.ask && a.approval == b.approval && a.busy == b.busy && a.backup == b.backup
    }
}

/// One line of `fleet restart --json`.
public struct RestartEvent: Decodable, Sendable {
    public let step: String
    public let state: String
    public let detail: String
    @Lenient public var error: String?
    /// A command to copy.
    @Lenient public var copy: String?
    /// An address to open (Screen Sharing).
    @Lenient public var open: String?
    @Lenient public var back: [String]?
    @Lenient public var missing: [String]?
    /// Password step: whether that Mac really checked it (sudo there may ask for none).
    @Lenient public var verified: Bool?

    public static func decode(_ d: Data) -> RestartEvent? { try? JSONDecoder().decode(RestartEvent.self, from: d) }
}

/// A restart as it goes: the steps in order, each with its last word.
public struct RestartProgress: Equatable, Sendable {
    public enum State: String, Sendable { case waiting, running, done, needsUser = "needs-user", failed, skipped }
    public struct Step: Equatable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public var state: State = .waiting
        public var detail: String?
        public var copy: String?
        public var open: String?
    }

    public private(set) var steps: [Step] = [
        Step(id: "check", title: "Check the Mac"), Step(id: "password", title: "Check the password"),
        Step(id: "restart", title: "Restart"), Step(id: "wait", title: "Wait for it to come back"),
        Step(id: "claude", title: "Claude's login"), Step(id: "login", title: "Login on its screen"),
        Step(id: "summary", title: "What is back")
    ]
    public private(set) var back: [String] = []
    public private(set) var missing: [String] = []
    public private(set) var error: String?
    /// The process has ended: nothing more will come.
    public private(set) var ended = false

    public init() {}

    public mutating func apply(_ e: RestartEvent) {
        guard let i = steps.firstIndex(where: { $0.id == e.step }) else { return }
        steps[i].state = State(rawValue: e.state) ?? .running
        steps[i].detail = e.detail
        steps[i].copy = e.copy
        steps[i].open = e.open
        if e.state == "failed" { error = e.error ?? "failed" }
        if e.step == "summary" { back = e.back ?? []; missing = e.missing ?? [] }
    }

    /// The process ended. A step still running then has no answer: said, not left spinning.
    public mutating func end() {
        ended = true
        guard !succeeded, error == nil else { return }
        error = "no-answer"
        if let i = steps.lastIndex(where: { $0.state == .running || $0.state == .needsUser }) {
            steps[i].state = .failed
            steps[i].detail = restartSent
                ? "The connection to this step was lost. The Mac was told to restart; check it yourself."
                : "It stopped without an answer. Nothing was restarted."
        }
    }

    public func state(_ id: String) -> State { steps.first { $0.id == id }?.state ?? .waiting }
    public var passwordAccepted: Bool { state("password") == .done }
    /// The Mac may have been told to restart (stopping now doesn't take that back).
    public var restartSent: Bool { state("restart") != .waiting }
    public var succeeded: Bool { state("summary") == .done }

    /// A message to pass on to whoever works on that Mac.
    public func message(mac: String) -> String {
        var t = "\(mac) was restarted."
        if !back.isEmpty { t += " Back: \(back.joined(separator: ", "))." }
        if !missing.isEmpty { t += " Not back yet: \(missing.joined(separator: ", "))." }
        return t + " Please check what else has to be started again."
    }
}

/// A secret only one private key can open: a fresh key pair per secret, its shared secret
/// with the reader's key, AES-GCM. Sealing needs the public key only (so no Touch ID).
public struct SealedSecret: Codable, Equatable, Sendable {
    public let ephemeral: Data
    public let box: Data
    private static let info = Data("overclaude restart password v1".utf8)

    public static func seal(_ secret: Data, to reader: P256.KeyAgreement.PublicKey, for owner: String) throws -> SealedSecret {
        let e = P256.KeyAgreement.PrivateKey()
        let key = derive(try e.sharedSecretFromKeyAgreement(with: reader))
        // Its owner (`RestartCheck.identity`) is bound in: it never opens for another Mac or
        // user, even when the same name leads there.
        let b = try AES.GCM.seal(secret, using: key, authenticating: Data(owner.utf8))
        return SealedSecret(ephemeral: e.publicKey.rawRepresentation, box: b.combined!)
    }

    /// `agree` does the private key's half (in the Secure Enclave: this is where Touch ID asks).
    public func open(for owner: String, agree: (P256.KeyAgreement.PublicKey) throws -> SharedSecret) throws -> Data {
        let key = Self.derive(try agree(try P256.KeyAgreement.PublicKey(rawRepresentation: ephemeral)))
        return try AES.GCM.open(try AES.GCM.SealedBox(combined: box), using: key, authenticating: Data(owner.utf8))
    }

    private static func derive(_ s: SharedSecret) -> SymmetricKey {
        s.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(), sharedInfo: info, outputByteCount: 32)
    }
}
