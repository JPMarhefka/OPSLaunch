// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import CryptoKit

/// Fixed diagnostic input; no production catalog entries or caller paths.
public struct Native29RawGeometry: Decodable, Sendable {
    public static let namespace = "Native29RawGeometry"
    public static let contextFile = "Native29RawGeometry.json"
    public static let contextSHA256 = "50a06aef8d376b2e9b184fbcbc3cf1c14bf26bf6ae510096a07d128ce42e4494"
    public struct Model: Decodable, Sendable {
        public let id: String
        public let member: String
        public let bytes: Int
        public let sha256: String

        public func validate(_ data: Data) throws {
            guard data.count == bytes, Native29RawGeometry.digest(data) == sha256 else {
                throw Failure.modelIdentity(id)
            }
        }
    }
    public let models: [Model]
    public let canonical: Model
    public let normalLimitation: String
    public let expectedBinaryOutputBytesMac: Int
    public enum Failure: Error, Equatable { case contextIdentity, modelIdentity(String), staleGeneration, deadline }

    public static func load(_ data: Data) throws -> Self {
        guard digest(data) == contextSHA256 else { throw Failure.contextIdentity }
        return try JSONDecoder().decode(Self.self, from: data)
    }
    public static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    /// Used at each await/write boundary, not a claim that RealityKit cancels
    /// its internal import. Late completion cannot publish into a new run.
    public static func check(session: Native29SourceBaselineSession, generation: UInt64,
                             deadline: Date, now: Date = Date()) throws {
        try Task.checkCancellation()
        guard session.accepts(generation: generation) else { throw Failure.staleGeneration }
        guard now < deadline else { throw Failure.deadline }
    }
}

/// An operation can change while the source session generation stays fixed.
/// Timer callbacks must match this ticket as well as the session generation.
public struct Native29RawGeometryDeadline: Sendable {
    public struct Ticket: Equatable, Sendable {
        fileprivate let serial: UInt64
        public let date: Date
    }
    private var serial: UInt64 = 0
    public private(set) var current: Ticket?
    public init() {}
    @discardableResult public mutating func arm(until date: Date) -> Ticket {
        serial &+= 1
        let ticket = Ticket(serial: serial, date: date)
        current = ticket
        return ticket
    }
    public func accepts(_ ticket: Ticket) -> Bool { current == ticket }
    public mutating func clear() { serial &+= 1; current = nil }
}
#endif
