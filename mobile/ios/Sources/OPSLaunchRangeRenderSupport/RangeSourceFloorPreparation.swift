// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

/// Complete source/native model correspondence. Values are inert declarations;
/// only a later internal exact descendant may construct a resolved cohort.
public struct RangeSourceFloorModelBinding: Codable,Equatable,Sendable {
    public let resourceID,sourceResourceID,sourcePayloadSHA256,prototypeID,ownerID,framePayloadSHA256:String
    public let cornerCount:UInt32
    public let sourceOwnerMatrixBits:[UInt32]
    public let frameIdentity:RangeSourceFloorFrameIdentity
    public let sections:[RangeSourceFloorSection]
    private enum CodingKeys:String,CodingKey,CaseIterable { case resourceID,sourceResourceID,sourcePayloadSHA256,prototypeID,ownerID,framePayloadSHA256,cornerCount,sourceOwnerMatrixBits,frameIdentity,sections }
    public init(from decoder:Decoder)throws {
        let c=try rangeImageWireContainer(decoder,CodingKeys.self)
        resourceID=try c.decode(String.self,forKey:.resourceID);sourceResourceID=try c.decode(String.self,forKey:.sourceResourceID)
        sourcePayloadSHA256=try c.decode(String.self,forKey:.sourcePayloadSHA256);prototypeID=try c.decode(String.self,forKey:.prototypeID)
        ownerID=try c.decode(String.self,forKey:.ownerID);framePayloadSHA256=try c.decode(String.self,forKey:.framePayloadSHA256)
        cornerCount=try c.decode(UInt32.self,forKey:.cornerCount);sourceOwnerMatrixBits=try c.decode([UInt32].self,forKey:.sourceOwnerMatrixBits)
        frameIdentity=try c.decode(RangeSourceFloorFrameIdentity.self,forKey:.frameIdentity);sections=try c.decode([RangeSourceFloorSection].self,forKey:.sections)
    }
    public func validate(program:RangeSourceFloorProgram)throws {
        try RangeSourceFloorContract.require([resourceID,sourceResourceID,prototypeID,ownerID].allSatisfy{!$0.isEmpty && $0.utf8.count<=512} && resourceID != sourceResourceID && [sourcePayloadSHA256,framePayloadSHA256].allSatisfy(RangeSuppliedTextureContract.hash) && frameIdentity.orderedHashes.allSatisfy(RangeSuppliedTextureContract.hash),"floor-model-identity")
        let identity:[UInt32]=[1065353216,0,0,0,0,1065353216,0,0,0,0,1065353216,0,0,0,0,1065353216]
        try RangeSourceFloorContract.require(sourceOwnerMatrixBits==identity,"floor-source-owner-matrix")
        try RangeSourceFloorContract.validateSections(sections,program:program)
        _=try RangeSourceFloorFrame.expectedBytes(cornerCount:Int(cornerCount),sectionCount:sections.count)
        try RangeSourceFloorContract.require(sections.reduce(UInt64(0)){$0+UInt64($1.triangleCount)}*3==UInt64(cornerCount),"floor-model-section-total")
    }
    public func canonicalBytes(program:RangeSourceFloorProgram)throws->Data {
        try validate(program:program);var w=RangeFourImageWriter();try w.string("Native29SourceFloorModelCanonicalV1")
        for s in [program.rawValue,resourceID,sourceResourceID,sourcePayloadSHA256,prototypeID,ownerID,framePayloadSHA256,RangeSourceFloorContract.policies["permutation"]!] { try w.string(s) }
        w.uint(cornerCount);sourceOwnerMatrixBits.forEach{w.uint($0)};for h in frameIdentity.orderedHashes { try w.string(h) }
        w.uint(UInt32(sections.count))
        for s in sections { w.uint(s.sourceSlot);w.uint(s.triangleCount);for v in [s.dataMaterial,s.effectiveMaterial,s.link] { try w.string(v) } }
        return w.data
    }
}

/// No public initializer, Codable conformance, or manifest recipe registration.
/// The internal construction seam is for a future exact compiled context and
/// @testable evidence. A source record or producer flag cannot mint this type.
public struct RangeResolvedSourceFloorCohort:Sendable {
    public let contextIdentity,identity:String
    public let binding:RangeSourceFloorBinding
    public let model:RangeSourceFloorModelBinding
    public let resources:[RangeBakedResource]
    init(contextIdentity:String,binding:RangeSourceFloorBinding,model:RangeSourceFloorModelBinding,resources:[RangeBakedResource])throws {
        try RangeSourceFloorContract.require(!contextIdentity.isEmpty,"floor-context-identity")
        try RangeSourceFloorContract.validate(binding);try model.validate(program:binding.program)
        try RangeSourceFloorContract.require(resources.count==4 && !resources.contains{$0.id==model.resourceID},"floor-four-resources")
        for (m,r) in zip(binding.maps,resources) {
            try RangeSuppliedTextureContract.validate(resource:r)
            try RangeSourceFloorContract.require(r.id==m.resourceID && r.sha256==m.payloadSHA256 && r.suppliedTextureMips==m.suppliedTextureMips,"floor-resolved-role")
        }
        var w=RangeFourImageWriter();try w.string(contextIdentity);try w.bytes(RangeSourceFloorContract.canonicalBytes(binding));try w.bytes(model.canonicalBytes(program:binding.program))
        self.contextIdentity=contextIdentity;self.identity=RangeCanonicalWire.sha256Hex(w.data);self.binding=binding;self.model=model;self.resources=resources
    }
    public var dependencyIDs:Set<String> { Set(resources.map(\.id)).union([model.resourceID]) }
    public func validate(frame:RangeSourceFloorFrame)throws {
        try RangeSourceFloorContract.require(frame.identity==model.frameIdentity && frame.payloadSHA256==model.framePayloadSHA256 && frame.cornerCount==Int(model.cornerCount) && frame.parts.map(\.sourceSlot)==model.sections.map{Int($0.sourceSlot)} && frame.parts.map{$0.indexCount/3}==model.sections.map{Int($0.triangleCount)},"floor-model-frame")
    }
}

/// A separate ticket type prevents accidental Bunker/Ramp ticket reuse. The
/// existing four-map lifecycle implementation is reused without alteration.
public struct RangeSourceFloorPreparation:Sendable {
    public struct Ticket:Equatable,Hashable,Sendable {
        fileprivate let base:RangeSourceBunkerPreparation.Ticket
        public var identity:String { base.identity }
        public var generation:UInt64 { base.generation }
        public var dependencyIDs:Set<String> { base.dependencyIDs }
    }
    private var state=RangeSourceBunkerPreparation()
    public init(){}
    public mutating func begin(cohort:RangeResolvedSourceFloorCohort,residentIDs:Set<String>)->Ticket? {
        state.begin(identity:cohort.identity,modelResourceID:cohort.model.resourceID,mapIDs:Set(cohort.resources.map(\.id)),residentIDs:residentIDs).map{Ticket(base:$0)}
    }
    public func requireCurrent(_ ticket:Ticket,cohort:RangeResolvedSourceFloorCohort,residentIDs:Set<String>)throws {
        try RangeSourceFloorContract.require(ticket.identity==cohort.identity && ticket.dependencyIDs==cohort.dependencyIDs,"floor-ticket-cohort")
        try state.requireCurrent(ticket.base,residentIDs:residentIDs)
    }
    public func isReady(_ ticket:Ticket)->Bool { state.isReady(ticket.base) }
    public mutating func publish(_ ticket:Ticket,residentIDs:Set<String>)->Bool { state.publish(ticket.base,residentIDs:residentIDs) }
    @discardableResult public mutating func retire(dependingOn id:String)->[Ticket] { state.retire(dependingOn:id).map{Ticket(base:$0)} }
    /// Actual runtime and software controls use this exact await order. Preflight
    /// returns Void, so validation cannot retain a texture dictionary across await.
    @MainActor public static func withProgram<P,R>(preflight:()throws->Void,createProgram:()async throws->P,construct:(P)throws->R)async throws->R {
        try preflight();try Task.checkCancellation();let program=try await createProgram();try Task.checkCancellation();return try construct(program)
    }
}
