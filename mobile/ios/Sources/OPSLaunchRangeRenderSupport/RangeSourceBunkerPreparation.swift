import Foundation

/// Publication state only: this does not mint source authority. The loader
/// supplies an identity from its immutable prepared material capability.
public struct RangeSourceBunkerPreparation: Sendable {
    public struct Ticket: Equatable, Hashable, Sendable {
        public let identity: String
        public let modelResourceID: String
        public let dependencyIDs: Set<String>
        public let generation: UInt64
        fileprivate init(identity: String, modelResourceID: String, dependencyIDs: Set<String>, generation: UInt64) {
            self.identity = identity; self.modelResourceID = modelResourceID
            self.dependencyIDs = dependencyIDs; self.generation = generation
        }
    }
    private var nextGeneration: UInt64 = 0
    private var current: [String: Ticket] = [:]
    private var ready: Set<Ticket> = []
    public init() {}
    public mutating func begin(identity: String, modelResourceID: String, mapIDs: Set<String>, residentIDs: Set<String>) -> Ticket? {
        let dependencies = mapIDs.union([modelResourceID])
        guard !identity.isEmpty, !modelResourceID.isEmpty, mapIDs.count == 4,
              !mapIDs.contains(modelResourceID), dependencies.isSubset(of: residentIDs) else { return nil }
        if let existing = current[identity] {
            return existing.modelResourceID == modelResourceID && existing.dependencyIDs == dependencies ? existing : nil
        }
        nextGeneration &+= 1
        let ticket = Ticket(identity: identity, modelResourceID: modelResourceID,
                            dependencyIDs: dependencies, generation: nextGeneration)
        current[identity] = ticket
        return ticket
    }
    public func isCurrent(_ ticket: Ticket) -> Bool { current[ticket.identity] == ticket }
    /// Called by the weak live-resource provider both before and after the
    /// asynchronous Program boundary. No resource handles are retained here.
    public func requireCurrent(_ ticket: Ticket, residentIDs: Set<String>) throws {
        try Task.checkCancellation()
        guard isCurrent(ticket), ticket.dependencyIDs.isSubset(of: residentIDs) else { throw CancellationError() }
    }
    public func isReady(_ ticket: Ticket) -> Bool { isCurrent(ticket) && ready.contains(ticket) }
    public mutating func publish(_ ticket: Ticket, residentIDs: Set<String>) -> Bool {
        guard isCurrent(ticket), ticket.dependencyIDs.isSubset(of: residentIDs) else { return false }
        ready.insert(ticket)
        return true
    }
    @discardableResult public mutating func retire(dependingOn resourceID: String) -> [Ticket] {
        let retired = current.values.filter { $0.dependencyIDs.contains(resourceID) }.sorted { $0.generation < $1.generation }
        for ticket in retired { current[ticket.identity] = nil; ready.remove(ticket) }
        return retired
    }
}
