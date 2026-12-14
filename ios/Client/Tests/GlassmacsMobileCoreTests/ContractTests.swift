import Foundation
import XCTest
@testable import GlassmacsMobileCore

final class ContractTests: XCTestCase {
    let original = String(repeating: "a", count: 64)
    let modified = String(repeating: "b", count: 64)

    func document(_ hash: String) throws -> DocumentRevision {
        try .init(provider: "files", documentID: "project/x.R",
                  revision: "rev-1", sha256Hex: hash)
    }

    func session(_ incarnation: String = "run-a") throws -> SessionIdentity {
        try .init(hostID: "research-mac", sessionID: "R1", incarnation: incarnation)
    }

    func testBufferMustMatchDocumentDigest() throws {
        let good = try CommandSubmission(
            requestID: UUID(), source: document(original), target: session(),
            operation: .buffer, payloadUTF8: "x <- 3", payloadSHA256Hex: original)
        XCTAssertEqual(good.source.sha256Hex, good.payloadSHA256Hex)
        XCTAssertThrowsError(try CommandSubmission(
            requestID: UUID(), source: document(original), target: session(),
            operation: .buffer, payloadUTF8: "x <- 3", payloadSHA256Hex: modified))
        // Selection bytes can differ from the versioned complete document.
        XCTAssertNoThrow(try CommandSubmission(
            requestID: UUID(), source: document(original), target: session(),
            operation: .selection, payloadUTF8: "x <- 3", payloadSHA256Hex: modified))
    }

    func testRevisionAndTargetCannotBeInferredFromFilenameAlone() throws {
        XCTAssertThrowsError(try document("not-sha256"))
        XCTAssertThrowsError(try SessionIdentity(hostID: "", sessionID: "R1",
                                                 incarnation: "run-a"))
        let first = try session("run-a")
        let second = try session("run-b")
        XCTAssertNotEqual(first, second)
    }

    func testSharedProviderConflictNeverOverwrites() throws {
        XCTAssertEqual(try SaveDecision.evaluate(
            base: original, current: original, proposed: modified), .write)
        XCTAssertEqual(try SaveDecision.evaluate(
            base: original, current: modified, proposed: original), .conflict)
        XCTAssertEqual(try SaveDecision.evaluate(
            base: original, current: modified, proposed: modified), .noChange)
        XCTAssertThrowsError(try SaveDecision.evaluate(
            base: "bad", current: original, proposed: modified))
    }

    func testReconnectPreservesGapsAndRejectsOldIncarnation() throws {
        var cursor = SessionEventCursor(target: try session())
        XCTAssertEqual(cursor.accept(OutputEvent(target: try session(),
                                                 cursor: 1, kind: "output")), .applied)
        XCTAssertEqual(cursor.accept(OutputEvent(target: try session(),
                                                 cursor: 1, kind: "output")), .duplicate)
        XCTAssertEqual(cursor.accept(OutputEvent(target: try session(),
                                                 cursor: 4, kind: "output")),
                       .gap(expected: 2, received: 4))
        XCTAssertEqual(cursor.lastCursor, 1)
        cursor.attach(to: try session("run-b"))
        XCTAssertEqual(cursor.accept(OutputEvent(target: try session(),
                                                 cursor: 2, kind: "output")),
                       .wrongSession)
        XCTAssertEqual(cursor.lastCursor, 0)
    }

    func testPromptReturnDoesNotProveRSuccess() {
        XCTAssertFalse(ExecutionEvidence.promptReturned.provesSuccess)
        XCTAssertFalse(ExecutionEvidence.uncertain.provesSuccess)
        XCTAssertTrue(ExecutionEvidence.succeededVerified.provesSuccess)
    }
}
