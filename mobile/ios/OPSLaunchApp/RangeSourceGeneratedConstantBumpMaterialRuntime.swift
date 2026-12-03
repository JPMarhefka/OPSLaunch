import Foundation
import Metal
import RealityKit
import OPSLaunchRangeRenderSupport

enum RangeSourceGeneratedConstantBumpMaterialRuntimeError: Error, CustomStringConvertible {
    case unsupportedOS
    case normalTransportUnverified
    case invalidUniforms
    case candidateIdentityMismatch
    case defaultLibraryUnavailable

    var description: String {
        switch self {
        case .unsupportedOS: return "source-generated-constant-bump-ios26-required"
        case .normalTransportUnverified: return "source-generated-constant-bump-native-tangent-basis-unverified"
        case .invalidUniforms: return "source-generated-constant-bump-uniform-layout-or-value-invalid"
        case .candidateIdentityMismatch: return "source-generated-constant-bump-diagnostic-candidate-identity-mismatch"
        case .defaultLibraryUnavailable: return "source-generated-constant-bump-default-library-unavailable"
        }
    }
}

/// Five Float4 lanes (80 bytes) mirror the dedicated Metal surface exactly.
/// Every value is derived from the authenticated source binding; there is no
/// caller-supplied palette, scale, distance, or invert knob.
struct RangeSourceGeneratedConstantBumpUniforms {
    var frameScale: SIMD4<Float> = .zero
    var frameLocation: SIMD4<Float> = .zero
    var baseColor: SIMD4<Float> = .zero
    var surface: SIMD4<Float> = .zero
    var bump: SIMD4<Float> = .zero

    init(_ resolved: RangeResolvedSourceGeneratedConstantBump) throws {
        let binding = resolved.binding
        let model = binding.models[0]
        func f(_ bits: UInt32) -> Float { Float(bitPattern: bits) }
        guard model.texspaceCenterBits.count == 3, model.texspaceSizeBits.count == 3 else {
            throw RangeSourceGeneratedConstantBumpMaterialRuntimeError.invalidUniforms
        }
        let frame = try RangeSourceGeneratedConstantBumpFrame(
            center: SIMD3(f(model.texspaceCenterBits[0]), f(model.texspaceCenterBits[1]), f(model.texspaceCenterBits[2])),
            size: SIMD3(f(model.texspaceSizeBits[0]), f(model.texspaceSizeBits[1]), f(model.texspaceSizeBits[2])))
        guard binding.principled.baseColorBits.count == 4 else {
            throw RangeSourceGeneratedConstantBumpMaterialRuntimeError.invalidUniforms
        }
        frameScale = SIMD4(frame.scale.x, frame.scale.y, frame.scale.z, 1.0)
        frameLocation = SIMD4(frame.location.x, frame.location.y, frame.location.z, 0.0)
        baseColor = SIMD4(f(binding.principled.baseColorBits[0]),
                          f(binding.principled.baseColorBits[1]),
                          f(binding.principled.baseColorBits[2]),
                          f(binding.principled.alphaBits))
        surface = SIMD4(f(binding.principled.metallicBits),
                        f(binding.principled.roughnessBits),
                        f(binding.bump.strengthBits),
                        f(binding.bump.distanceBits))
        bump = SIMD4(f(binding.bump.filterWidthBits), binding.bump.invert ? -1.0 : 1.0, 1.0, 0.0)
        guard MemoryLayout<Self>.size == 80,
              MemoryLayout<Self>.stride == 80,
              MemoryLayout<Self>.alignment == 16,
              [frameScale.x, frameScale.y, frameScale.z, frameScale.w,
               frameLocation.x, frameLocation.y, frameLocation.z,
               baseColor.x, baseColor.y, baseColor.z, baseColor.w,
               surface.x, surface.y, surface.z, surface.w,
               bump.x, bump.y, bump.z].allSatisfy(\.isFinite),
              model.modelResourceID == RangeSourceGeneratedConstantBumpContract.modelResourceID else {
            throw RangeSourceGeneratedConstantBumpMaterialRuntimeError.invalidUniforms
        }
    }
}

@MainActor
enum RangeSourceGeneratedConstantBumpMaterialRuntime {
    static let diagnosticProgramIdentity = "opsLaunchRangeSourceGeneratedConstantBumpSurfaceV1"

    @available(iOS 26.0, macOS 26.0, *)
    static func makeMaterial(
        from _: PhysicallyBasedMaterial,
        resolved: RangeResolvedSourceGeneratedConstantBump,
        modelResourceID: String
    ) throws -> CustomMaterial {
        guard resolved.model.modelResourceID == modelResourceID else {
            throw RangeSourceGeneratedConstantBumpMaterialRuntimeError.normalTransportUnverified
        }
        throw RangeSourceGeneratedConstantBumpMaterialRuntimeError.normalTransportUnverified
    }

    /// DEBUG-only construction boundary for the unpublished row41 candidate.
    /// It builds a real typed CustomMaterial and retains the generated mesh in
    /// the candidate, but it does not attach, publish, or admit the material
    /// to any generic loader/default/profile route.  The normal transport and
    /// rendered backface contract therefore remain an explicit outer gate.
    #if DEBUG
    @available(iOS 26.0, macOS 26.0, *)
    static func makeDiagnosticMaterial(
        from base: PhysicallyBasedMaterial,
        candidate: RangeSourceGeneratedConstantBumpDiagnosticCandidate,
        resolved: RangeResolvedSourceGeneratedConstantBump,
        library suppliedLibrary: MTLLibrary? = nil
    ) async throws -> CustomMaterial {
        try Task.checkCancellation()
        guard candidate.variantIdentity == resolved.variantIdentity,
              candidate.programIdentity == diagnosticProgramIdentity,
              candidate.sourceCarrierSHA256.caseInsensitiveCompare(RangeSourceGeneratedConstantBumpContract.modelSHA256) == .orderedSame,
              resolved.model.modelResourceID == RangeSourceGeneratedConstantBumpContract.modelResourceID else {
            throw RangeSourceGeneratedConstantBumpMaterialRuntimeError.candidateIdentityMismatch
        }
        do {
            try RangeSourceGeneratedConstantBumpMeshRuntime.validateCandidate(candidate, resolved: resolved)
        } catch {
            throw RangeSourceGeneratedConstantBumpMaterialRuntimeError.candidateIdentityMismatch
        }
        let uniforms = try RangeSourceGeneratedConstantBumpUniforms(resolved)
        guard let library = suppliedLibrary ?? MTLCreateSystemDefaultDevice()?.makeDefaultLibrary() else {
            throw RangeSourceGeneratedConstantBumpMaterialRuntimeError.defaultLibraryUnavailable
        }
        var descriptor = CustomMaterial.Program.Descriptor()
        descriptor.lightingModel = .lit
        let program = try await CustomMaterial.Program(
            surfaceShader: .init(named: diagnosticProgramIdentity, in: library),
            descriptor: descriptor)
        try Task.checkCancellation()
        guard candidate.variantIdentity == resolved.variantIdentity,
              candidate.programIdentity == diagnosticProgramIdentity else {
            throw RangeSourceGeneratedConstantBumpMaterialRuntimeError.candidateIdentityMismatch
        }
        do {
            try RangeSourceGeneratedConstantBumpMeshRuntime.validateCandidate(candidate, resolved: resolved)
        } catch {
            throw RangeSourceGeneratedConstantBumpMaterialRuntimeError.candidateIdentityMismatch
        }
        var material = CustomMaterial(program: program)
        material.baseColor = .init(base.baseColor)
        material.roughness = .init(base.roughness)
        material.metallic = .init(base.metallic)
        material.specular = .init(base.specular)
        material.faceCulling = .none
        material.blending = .opaque
        material.withMutableUniforms(ofType: RangeSourceGeneratedConstantBumpUniforms.self,
                                     stage: .surfaceShader) { value, _ in value = uniforms }
        return material
    }
    #endif
}
