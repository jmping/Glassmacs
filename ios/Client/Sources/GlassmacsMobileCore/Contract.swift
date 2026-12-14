import Foundation

// Offline models only. No SSH client, server connection, shell execution or
// local R interpreter is created by this module.
public enum MobileProtocolError: Error, Equatable {
    case invalidDocument
    case invalidDigest
    case invalidTarget
    case invalidPayload
}

public struct DocumentRevision: Codable, Hashable, Sendable {
    public let provider: String
    public let documentID: String
    public let revision: String
    public let sha256Hex: String

    public init(provider: String, documentID: String,
                revision: String, sha256Hex: String) throws {
        guard !provider.isEmpty, !documentID.isEmpty, !revision.isEmpty,
              provider.utf8.count <= 100, documentID.utf8.count <= 1024,
              revision.utf8.count <= 256 else { throw MobileProtocolError.invalidDocument }
        guard Self.validDigest(sha256Hex) else { throw MobileProtocolError.invalidDigest }
        self.provider = provider
        self.documentID = documentID
        self.revision = revision
        self.sha256Hex = sha256Hex
    }

    public static func validDigest(_ string: String) -> Bool {
        string.utf8.count == 64 && string.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
    }
}

public struct SessionIdentity: Codable, Hashable, Sendable {
    public let hostID: String
    public let sessionID: String
    public let incarnation: String

    public init(hostID: String, sessionID: String, incarnation: String) throws {
        let fields = [hostID, sessionID, incarnation]
        guard fields.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256 }) else {
            throw MobileProtocolError.invalidTarget
        }
        self.hostID = hostID
        self.sessionID = sessionID
        self.incarnation = incarnation
    }
}

public enum RunOperation: String, Codable, Sendable {
    case line, selection, paragraph, buffer
}

public struct CommandSubmission: Codable, Equatable, Sendable {
    public let requestID: UUID
    public let source: DocumentRevision
    public let target: SessionIdentity
    public let operation: RunOperation
    public let payloadUTF8: String
    public let payloadSHA256Hex: String

    public init(requestID: UUID, source: DocumentRevision,
                target: SessionIdentity, operation: RunOperation,
                payloadUTF8: String, payloadSHA256Hex: String) throws {
        guard payloadUTF8.utf8.count <= 1_000_000,
              DocumentRevision.validDigest(payloadSHA256Hex) else {
            throw MobileProtocolError.invalidPayload
        }
        // The caller must compute the digest from the exact payload bytes;
        // the authenticated host verifies the digest before accepting.
        guard operation != .buffer || source.sha256Hex == payloadSHA256Hex else {
            throw MobileProtocolError.invalidPayload
        }
        self.requestID = requestID
        self.source = source
        self.target = target
        self.operation = operation
        self.payloadUTF8 = payloadUTF8
        self.payloadSHA256Hex = payloadSHA256Hex
    }
}

public enum SaveDecision: Equatable {
    case noChange, write, conflict

    public static func evaluate(base: String, current: String, proposed: String) throws -> Self {
        guard DocumentRevision.validDigest(base),
              DocumentRevision.validDigest(current),
              DocumentRevision.validDigest(proposed) else {
            throw MobileProtocolError.invalidDigest
        }
        if current == proposed { return .noChange }
        if current != base { return .conflict }
        return .write
    }
}

public struct OutputEvent: Codable, Hashable, Sendable {
    public let target: SessionIdentity
    public let cursor: UInt64
    public let kind: String

    public init(target: SessionIdentity, cursor: UInt64, kind: String) {
        self.target = target
        self.cursor = cursor
        self.kind = kind
    }
}

public enum EventAcceptance: Equatable {
    case applied
    case duplicate
    case gap(expected: UInt64, received: UInt64)
    case wrongSession
}

public struct SessionEventCursor {
    public private(set) var target: SessionIdentity
    public private(set) var lastCursor: UInt64

    public init(target: SessionIdentity, lastCursor: UInt64 = 0) {
        self.target = target
        self.lastCursor = lastCursor
    }

    public mutating func accept(_ event: OutputEvent) -> EventAcceptance {
        guard event.target == target else { return .wrongSession }
        guard event.cursor > lastCursor else { return .duplicate }
        guard lastCursor < UInt64.max, event.cursor == lastCursor + 1 else {
            return .gap(expected: lastCursor == UInt64.max ? UInt64.max : lastCursor + 1,
                        received: event.cursor)
        }
        lastCursor = event.cursor
        return .applied
    }

    // A new process incarnation requires an explicit attachment handshake.
    // Never silently carry the previous session's output cursor into it.
    public mutating func attach(to identity: SessionIdentity) {
        target = identity
        lastCursor = 0
    }
}

public enum ExecutionEvidence: Equatable {
    case accepted
    case queued
    case running
    case promptReturned
    case succeededVerified
    case failed
    case uncertain

    public var provesSuccess: Bool {
        self == .succeededVerified
    }
}
