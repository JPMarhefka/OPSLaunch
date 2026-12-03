import Foundation

/// Six Float4 lanes / 96 bytes / 16-byte alignment, shared with the MSL header.
/// The factory derives these solely from its immutable resolved bindings.
public struct RangeSourceRampWeightUniforms: Equatable, Sendable {
    public var endpoint0, endpoint1, row0, row1, row2, surface: SIMD4<Float>
    public init(binding b:RangeSourceRampWeightBinding) throws {
        try RangeSourceRampWeightMaterialContract.validate(b)
        func vector(_ words:[UInt32],_ w:Float)->SIMD4<Float> { .init(Float(bitPattern:words[0]),Float(bitPattern:words[1]),Float(bitPattern:words[2]),w) }
        endpoint0=vector(b.endpoint0Bits,Float(b.sourceSlot));endpoint1=vector(b.endpoint1Bits,0)
        row0=vector(Array(b.outputMatrixBits[0..<3]),0);row1=vector(Array(b.outputMatrixBits[3..<6]),0);row2=vector(Array(b.outputMatrixBits[6..<9]),0)
        surface = .init(Float(bitPattern:b.roughnessBits),Float(bitPattern:b.metallicBits),Float(bitPattern:b.opacityBits),18437)
        guard MemoryLayout<Self>.size==96 && MemoryLayout<Self>.stride==96 && MemoryLayout<Self>.alignment==16 else { throw RangeSourceRampWeightError.invalid("ramp-uniform-layout") }
    }
}

/// This check must be called for the new recipe before the legacy chooser's
/// outside-band fallback. Finite metadata alone never grants a domain.
public enum RangeSourceRampWeightDomain {
    public static func require(projectedPixels:Double,lod:RangeBakedLODVariant,profileID:String) throws {
        guard ["performance","balanced"].contains(profileID),lod.profileIDs?.contains(profileID)==true,
              lod.textureTier=="sourceScalar2k",projectedPixels.isFinite,lod.minProjectedPixels.isFinite,
              let upper=lod.maxProjectedPixels,upper.isFinite,upper>=lod.minProjectedPixels,
              projectedPixels>=lod.minProjectedPixels,projectedPixels<=upper else {
            throw RangeSourceRampWeightError.invalid("ramp-outside-selected-domain")
        }
    }
}
