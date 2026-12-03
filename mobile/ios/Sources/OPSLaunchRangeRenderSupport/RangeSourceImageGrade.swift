// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

public enum RangeSourceImageGradeError: Error, Equatable, Sendable {
    case invalid(String)
    case missingAuthority
    case authorityMismatch(String)
    case missingLease(String)
}

public enum RangeSourceImageGradeRoute: String, Codable, Equatable, Sendable {
    case generated, uv
}

// Unknown fields must not silently introduce a second coordinate/decode route.
struct RangeImageWireKey: CodingKey {
    let stringValue: String
    let intValue: Int? = nil
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}
func rangeImageWireContainer<K: CodingKey & CaseIterable>(_ decoder: Decoder, _ type: K.Type) throws -> KeyedDecodingContainer<K> {
    let raw = try decoder.container(keyedBy: RangeImageWireKey.self)
    let allowed = Set(K.allCases.map(\.stringValue))
    guard raw.allKeys.allSatisfy({ allowed.contains($0.stringValue) }) else {
        throw RangeSourceImageGradeError.invalid("unknown-wire-field")
    }
    return try decoder.container(keyedBy: type)
}

public struct RangeSourceImageGradeProof: Codable, Equatable, Sendable {
    public let documentSHA256: String
    public let jsonPointer: String
    private enum CodingKeys: String, CodingKey, CaseIterable { case documentSHA256, jsonPointer }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        documentSHA256 = try c.decode(String.self, forKey: .documentSHA256)
        jsonPointer = try c.decode(String.self, forKey: .jsonPointer)
    }
}

public struct RangeSourceImageGradeParameters: Codable, Equatable, Sendable {
    public let warmFactorBits: UInt32
    public let warmTintBits: [UInt32]
    public let hueBits: UInt32
    public let saturationBits: UInt32
    public let valueBits: UInt32
    public let hsvFactorBits: UInt32
    public let aoFactorBits: UInt32
    public let finalFactorBits: UInt32
    public let finalTintBits: [UInt32]
    private enum CodingKeys: String, CodingKey, CaseIterable { case warmFactorBits, warmTintBits, hueBits, saturationBits, valueBits, hsvFactorBits, aoFactorBits, finalFactorBits, finalTintBits }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        warmFactorBits = try c.decode(UInt32.self, forKey: .warmFactorBits)
        warmTintBits = try c.decode([UInt32].self, forKey: .warmTintBits)
        hueBits = try c.decode(UInt32.self, forKey: .hueBits)
        saturationBits = try c.decode(UInt32.self, forKey: .saturationBits)
        valueBits = try c.decode(UInt32.self, forKey: .valueBits)
        hsvFactorBits = try c.decode(UInt32.self, forKey: .hsvFactorBits)
        aoFactorBits = try c.decode(UInt32.self, forKey: .aoFactorBits)
        finalFactorBits = try c.decode(UInt32.self, forKey: .finalFactorBits)
        finalTintBits = try c.decode([UInt32].self, forKey: .finalTintBits)
    }
}

public struct RangeSourceImageGradeImageCoordinates: Codable, Equatable, Sendable {
    public let route: RangeSourceImageGradeRoute
    public let mappingType: String
    public let locationBits: [UInt32]
    public let rotationEulerBits: [UInt32]
    public let scaleBits: [UInt32]
    public let projection: String
    public let extensionMode: String
    public let interpolation: String
    private enum CodingKeys: String, CodingKey, CaseIterable { case route, mappingType, locationBits, rotationEulerBits, scaleBits, projection, extensionMode, interpolation }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        route = try c.decode(RangeSourceImageGradeRoute.self, forKey: .route)
        mappingType = try c.decode(String.self, forKey: .mappingType)
        locationBits = try c.decode([UInt32].self, forKey: .locationBits)
        rotationEulerBits = try c.decode([UInt32].self, forKey: .rotationEulerBits)
        scaleBits = try c.decode([UInt32].self, forKey: .scaleBits)
        projection = try c.decode(String.self, forKey: .projection)
        extensionMode = try c.decode(String.self, forKey: .extensionMode)
        interpolation = try c.decode(String.self, forKey: .interpolation)
    }
}

public struct RangeSourceImageGradeNormalMap: Codable, Equatable, Sendable {
    public let strengthBits: UInt32
    public let space: String
    public let base: String
    public let convention: String
    public let requestedUVMap: String
    private enum CodingKeys: String, CodingKey, CaseIterable { case strengthBits, space, base, convention, requestedUVMap }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        strengthBits = try c.decode(UInt32.self, forKey: .strengthBits)
        space = try c.decode(String.self, forKey: .space)
        base = try c.decode(String.self, forKey: .base)
        convention = try c.decode(String.self, forKey: .convention)
        requestedUVMap = try c.decode(String.self, forKey: .requestedUVMap)
    }
}

public struct RangeSourceImageGradeCoordinateContext: Codable, Equatable, Sendable {
    public let fromInstancer: Bool
    public let coordinateObjectName: String?
    public let coordinateNodeMuted: Bool
    public let mappingNodeMuted: Bool
    public let sourceEvidence: RangeSourceImageGradeProof
    private enum CodingKeys: String, CodingKey, CaseIterable { case fromInstancer, coordinateObjectName, coordinateNodeMuted, mappingNodeMuted, sourceEvidence }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        fromInstancer = try c.decode(Bool.self, forKey: .fromInstancer)
        guard c.contains(.coordinateObjectName) else { throw RangeSourceImageGradeError.invalid("missing-object-observation") }
        coordinateObjectName = try c.decodeIfPresent(String.self, forKey: .coordinateObjectName)
        coordinateNodeMuted = try c.decode(Bool.self, forKey: .coordinateNodeMuted)
        mappingNodeMuted = try c.decode(Bool.self, forKey: .mappingNodeMuted)
        sourceEvidence = try c.decode(RangeSourceImageGradeProof.self, forKey: .sourceEvidence)
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(fromInstancer, forKey: .fromInstancer)
        if let coordinateObjectName { try c.encode(coordinateObjectName, forKey: .coordinateObjectName) }
        else { try c.encodeNil(forKey: .coordinateObjectName) }
        try c.encode(coordinateNodeMuted, forKey: .coordinateNodeMuted)
        try c.encode(mappingNodeMuted, forKey: .mappingNodeMuted)
        try c.encode(sourceEvidence, forKey: .sourceEvidence)
    }
}

public struct RangeSourceImageGradeModel: Codable, Equatable, Sendable {
    public let modelResourceID: String
    public let modelSHA256: String
    public let normalUVName: String
    public let normalUVIndex: UInt32
    public let sourceEvidence: RangeSourceImageGradeProof
    public let positionAttribute: String?
    public let modelPositionToSourceLocal: String?
    public let texspaceCenterBits: [UInt32]?
    public let texspaceSizeBits: [UInt32]?
    public let imageUVName: String?
    public let imageUVIndex: UInt32?
    private enum CodingKeys: String, CodingKey, CaseIterable { case modelResourceID, modelSHA256, normalUVName, normalUVIndex, sourceEvidence, positionAttribute, modelPositionToSourceLocal, texspaceCenterBits, texspaceSizeBits, imageUVName, imageUVIndex }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        let generatedKeys: [CodingKeys] = [.positionAttribute, .modelPositionToSourceLocal, .texspaceCenterBits, .texspaceSizeBits]
        let uvKeys: [CodingKeys] = [.imageUVName, .imageUVIndex]
        guard (generatedKeys.allSatisfy(c.contains) && uvKeys.allSatisfy { !c.contains($0) }) ||
              (uvKeys.allSatisfy(c.contains) && generatedKeys.allSatisfy { !c.contains($0) }) else {
            throw RangeSourceImageGradeError.invalid("model-route-fields")
        }
        modelResourceID = try c.decode(String.self, forKey: .modelResourceID)
        modelSHA256 = try c.decode(String.self, forKey: .modelSHA256)
        normalUVName = try c.decode(String.self, forKey: .normalUVName)
        normalUVIndex = try c.decode(UInt32.self, forKey: .normalUVIndex)
        sourceEvidence = try c.decode(RangeSourceImageGradeProof.self, forKey: .sourceEvidence)
        positionAttribute = try c.decodeIfPresent(String.self, forKey: .positionAttribute)
        modelPositionToSourceLocal = try c.decodeIfPresent(String.self, forKey: .modelPositionToSourceLocal)
        texspaceCenterBits = try c.decodeIfPresent([UInt32].self, forKey: .texspaceCenterBits)
        texspaceSizeBits = try c.decodeIfPresent([UInt32].self, forKey: .texspaceSizeBits)
        imageUVName = try c.decodeIfPresent(String.self, forKey: .imageUVName)
        imageUVIndex = try c.decodeIfPresent(UInt32.self, forKey: .imageUVIndex)
    }
}

public struct RangeSourceImageGradeBinding: Codable, Equatable, Sendable {
    public let schemaVersion: UInt32
    public let sourceMaterialName: String
    public let sourceBlendSHA256: String
    public let sourceNodes: RangeSourceImageGradeProof
    public let colourOracleSHA256: String
    public let grade: RangeSourceImageGradeParameters
    public let imageCoordinates: RangeSourceImageGradeImageCoordinates
    public let normalMap: RangeSourceImageGradeNormalMap
    public let coordinateContext: RangeSourceImageGradeCoordinateContext
    public let models: [RangeSourceImageGradeModel]
    private enum CodingKeys: String, CodingKey, CaseIterable { case schemaVersion, sourceMaterialName, sourceBlendSHA256, sourceNodes, colourOracleSHA256, grade, imageCoordinates, normalMap, coordinateContext, models }
    public init(from decoder: Decoder) throws {
        let c = try rangeImageWireContainer(decoder, CodingKeys.self)
        schemaVersion = try c.decode(UInt32.self, forKey: .schemaVersion)
        sourceMaterialName = try c.decode(String.self, forKey: .sourceMaterialName)
        sourceBlendSHA256 = try c.decode(String.self, forKey: .sourceBlendSHA256)
        sourceNodes = try c.decode(RangeSourceImageGradeProof.self, forKey: .sourceNodes)
        colourOracleSHA256 = try c.decode(String.self, forKey: .colourOracleSHA256)
        grade = try c.decode(RangeSourceImageGradeParameters.self, forKey: .grade)
        imageCoordinates = try c.decode(RangeSourceImageGradeImageCoordinates.self, forKey: .imageCoordinates)
        normalMap = try c.decode(RangeSourceImageGradeNormalMap.self, forKey: .normalMap)
        coordinateContext = try c.decode(RangeSourceImageGradeCoordinateContext.self, forKey: .coordinateContext)
        models = try c.decode([RangeSourceImageGradeModel].self, forKey: .models)
    }
}

