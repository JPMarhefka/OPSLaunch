import Foundation

/// CPU publication state, never source authority or a native allocation claim.
public struct RangeSourceRampWeightPreparation: Sendable {
    public struct Ticket: Hashable, Sendable {
        public let identity, modelResourceID: String
        public let materialIDs, dependencyIDs: Set<String>
        public let generation: UInt64
        fileprivate init(identity: String, modelResourceID: String, materialIDs: Set<String>, dependencyIDs: Set<String>, generation: UInt64) {
            self.identity = identity; self.modelResourceID = modelResourceID
            self.materialIDs = materialIDs; self.dependencyIDs = dependencyIDs; self.generation = generation
        }
    }
    private var nextGeneration: UInt64 = 0
    private var current: [String: Ticket] = [:]
    private var ready: Set<Ticket> = []
    public init() {}
    public mutating func begin(identity: String, modelResourceID: String, materialIDs: Set<String>, mapIDs: Set<String>, residentIDs: Set<String>) -> Ticket? {
        let dependencies = mapIDs.union([modelResourceID])
        guard !identity.isEmpty, !modelResourceID.isEmpty, materialIDs.count == 3, mapIDs.count == 3,
              !materialIDs.contains(""), !mapIDs.contains(""), !mapIDs.contains(modelResourceID),
              dependencies.isSubset(of: residentIDs) else { return nil }
        if let old = current[identity] {
            return old.modelResourceID == modelResourceID && old.materialIDs == materialIDs && old.dependencyIDs == dependencies ? old:nil
        }
        guard nextGeneration < UInt64.max else { return nil }
        nextGeneration += 1
        let ticket = Ticket(identity:identity,modelResourceID:modelResourceID,materialIDs:materialIDs,dependencyIDs:dependencies,generation:nextGeneration)
        current[identity] = ticket
        return ticket
    }
    public func isCurrent(_ ticket: Ticket) -> Bool { current[ticket.identity] == ticket }
    public func isReady(_ ticket: Ticket) -> Bool { isCurrent(ticket) && ready.contains(ticket) }
    public func requireCurrent(_ ticket: Ticket, residentIDs: Set<String>) throws {
        try Task.checkCancellation()
        guard isCurrent(ticket), ticket.dependencyIDs.isSubset(of:residentIDs) else { throw CancellationError() }
    }
    public mutating func publish(_ ticket: Ticket, materialIDs: Set<String>, residentIDs: Set<String>) -> Bool {
        guard !Task.isCancelled, isCurrent(ticket), materialIDs == ticket.materialIDs,
              ticket.dependencyIDs.isSubset(of:residentIDs) else { return false }
        ready.insert(ticket);return true
    }
    @discardableResult public mutating func retire(dependingOn resourceID: String) -> [Ticket] {
        let tickets = current.values.filter { $0.dependencyIDs.contains(resourceID) }.sorted { $0.generation < $1.generation }
        for t in tickets { current[t.identity] = nil;ready.remove(t) }
        return tickets
    }
}

/// The actual runtime uses this boundary: preflight returns no texture handles;
/// finish must reacquire live handles synchronously after the one Program await.
@MainActor public enum RangeSourceRampWeightBatchBoundary {
    public static func prepare<Program, Batch>(preflight: () throws -> Void,
        program: () async throws -> Program, finish: (Program) throws -> Batch) async throws -> Batch {
        try Task.checkCancellation()
        try preflight()
        let p = try await program()
        try Task.checkCancellation()
        return try finish(p)
    }
}
