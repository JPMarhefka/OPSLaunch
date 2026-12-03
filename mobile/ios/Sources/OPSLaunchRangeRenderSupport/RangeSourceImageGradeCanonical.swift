// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation

private struct SourceImageWriter {
    var data = Data()
    mutating func uint(_ value: UInt32) { var le = value.littleEndian; withUnsafeBytes(of: &le) { data.append(contentsOf: $0) } }
    mutating func string(_ value: String) throws {
        guard let count = UInt32(exactly: value.utf8.count) else { throw RangeSourceImageGradeError.invalid("canonical-string-length") }
        uint(count); data.append(contentsOf: value.utf8)
    }
    mutating func flag(_ value: Bool) { data.append(value ? 1 : 0) }
    mutating func triple(_ bits: [UInt32]) { bits.forEach { uint($0) } }
    mutating func proof(_ p: RangeSourceImageGradeProof) throws { try string(p.documentSHA256); try string(p.jsonPointer) }
    mutating func model(_ m: RangeSourceImageGradeModel, route: RangeSourceImageGradeRoute) throws {
        try string(m.modelResourceID); try string(m.modelSHA256); try string(m.normalUVName); uint(m.normalUVIndex); try proof(m.sourceEvidence)
        if route == .generated {
            try string(m.positionAttribute!); try string(m.modelPositionToSourceLocal!); triple(m.texspaceCenterBits!); triple(m.texspaceSizeBits!)
        } else { try string(m.imageUVName!); uint(m.imageUVIndex!) }
    }
}

public enum RangeSourceImageGradeCanonical {
    /// Nil contributes no bytes to existing identities, not even a marker.
    public static func bytes(binding: RangeSourceImageGradeBinding?, mapResourceIDs: [String: String], resourcesByID: [String: RangeBakedResource]) throws -> Data {
        guard let b = binding else { return Data() }
        try RangeSourceImageGradeContract.validate(b)
        let resources = try RangeSourceImageGradeContract.resources(maps: mapResourceIDs, byID: resourcesByID)
        var w = SourceImageWriter()
        try w.string("Native29SourceFilteredImageGradeCanonicalV1"); w.uint(b.schemaVersion)
        try w.string(b.sourceMaterialName); try w.string(b.sourceBlendSHA256); try w.proof(b.sourceNodes); try w.string(b.colourOracleSHA256)
        let g = b.grade
        w.uint(g.warmFactorBits); w.triple(g.warmTintBits); w.uint(g.hueBits); w.uint(g.saturationBits); w.uint(g.valueBits); w.uint(g.hsvFactorBits); w.uint(g.aoFactorBits); w.uint(g.finalFactorBits); w.triple(g.finalTintBits)
        let c = b.imageCoordinates
        w.data.append(c.route == .generated ? 1 : 2); try w.string(c.mappingType); w.triple(c.locationBits); w.triple(c.rotationEulerBits); w.triple(c.scaleBits)
        try w.string(c.projection); try w.string(c.extensionMode); try w.string(c.interpolation)
        let n = b.normalMap
        w.uint(n.strengthBits); try w.string(n.space); try w.string(n.base); try w.string(n.convention); try w.string(n.requestedUVMap)
        let cc = b.coordinateContext
        w.flag(cc.fromInstancer); w.flag(cc.coordinateObjectName != nil)
        if let name = cc.coordinateObjectName { try w.string(name) }
        w.flag(cc.coordinateNodeMuted); w.flag(cc.mappingNodeMuted); try w.proof(cc.sourceEvidence)
        guard let count = UInt32(exactly: b.models.count) else { throw RangeSourceImageGradeError.invalid("canonical-model-count") }
        w.uint(count)
        for m in b.models.sorted(by: { RangeCanonicalWire.utf8OrdinalLess($0.modelResourceID, $1.modelResourceID) }) { try w.model(m, route: c.route) }
        for (role, r) in zip(RangeSourceImageGradeContract.resourceRoles, resources) {
            try w.string(role); try w.string(r.id); try w.string(r.sha256)
            try w.string(RangeTextureDecodeContract.canonicalSemantic(r.semantic!)!); try w.string(r.colorSpace!)
            try w.string(RangeTextureDecodeContract.resolvedFormat(for: r)); try w.string(RangeTextureDecodeContract.containerExtension(for: r))
            w.uint(UInt32(r.width!)); w.uint(UInt32(r.height!)); w.uint(UInt32(r.mipLevels!)); w.uint(UInt32(r.channels!))
            w.flag(r.textureDecode != nil)
            if let policy = r.textureDecode { w.uint(policy.schemaVersion); try w.string(policy.compression.rawValue); try w.string(policy.mipmaps.rawValue) }
        }
        return w.data
    }
    public static func modelDigest(_ model: RangeSourceImageGradeModel, route: RangeSourceImageGradeRoute) throws -> String {
        try RangeSourceImageGradeContract.validate(model, route: route)
        var w = SourceImageWriter(); try w.string("Native29SourceImageGradeModelCanonicalV1")
        w.data.append(route == .generated ? 1 : 2); try w.model(model, route: route)
        return RangeCanonicalWire.sha256Hex(w.data)
    }
}
