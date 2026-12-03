// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Metal
import RealityKit
import OPSLaunchRangeRenderSupport

/// Separate ABI: fourteen Float4 lanes, 224 bytes. All source values originate
/// in the prepared immutable binding. No caller palette, source flags or matrix.
struct RangeSourceBunkerUniforms {
    var mapping: SIMD4<Float>
    var tint: SIMD4<Float>
    var factors: SIMD4<Float>
    var noise: SIMD4<Float>
    var noiseWave: SIMD4<Float>
    var wave: SIMD4<Float>
    var grain0: SIMD4<Float>
    var grain1: SIMD4<Float>
    var slope: SIMD4<Float>
    var depth: SIMD4<Float>
    var flags: SIMD4<Float>
    var bump: SIMD4<Float>
    var weights: SIMD4<Float>
    var reserved: SIMD4<Float>

    init(_ b: RangeSourceBunkerBinding) throws {
        try RangeSourceBunkerContract.validate(b)
        func values(_ key:String)->[Float] { b.operationBits[key]!.map(Float.init(bitPattern:)) }
        func vector(_ key:String)->SIMD4<Float> { let a=values(key);return SIMD4(a[0],a[1],a[2],a.count>3 ? a[3]:0) }
        mapping=vector("objectScale")
        let t=values("tintRGB");tint=SIMD4(t[0],t[1],t[2],values("tintFactor")[0])
        factors=SIMD4(values("surfaceFactor")[0],values("normalStrength")[0],values("heightFactor")[0],values("rakeFactor")[0])
        noise=vector("grainNoise")
        let n=values("grainNoise"),w=values("rakeWave")
        noiseWave=SIMD4(n[4],w[0],w[1],w[2]);wave=SIMD4(w[3],w[4],w[5],0)
        let g0=values("grainRamp0"),g1=values("grainRamp1")
        grain0=SIMD4(g0[1],g0[2],g0[3],g0[0]);grain1=SIMD4(g1[1],g1[2],g1[3],g1[0])
        slope=vector("slopeRange");depth=vector("depthRange")
        flags=SIMD4(b.mapRangePolicy.clamp[0] ? 1:0,b.mapRangePolicy.clamp[1] ? 1:0,0,0)
        bump=vector("bump");weights=vector("colorToFloatWeights");reserved = .zero
        guard MemoryLayout<Self>.size==224 && MemoryLayout<Self>.stride==224 && MemoryLayout<Self>.alignment==16 else {
            throw RangeSourceBunkerError.invalid("native-uniform-layout")
        }
    }
}

/// The app and bounded native fixture call this exact asynchronous Program
/// constructor. Standard slots do not require iOS26 custom resource tables.
@MainActor
enum RangeSourceBunkerMaterialRuntime {
    typealias LiveResources = (textures: [String: TextureResource], leasedResourceIDs: Set<String>)
    @available(iOS 18.0, macOS 15.0, *)
    private static func handles(resolved: RangeResolvedSourceBunkerMaterial, modelResourceID: String,
        live: LiveResources) throws -> [TextureResource] {
        try resolved.requireLeases(live.leasedResourceIDs.intersection(Set(live.textures.keys)))
        guard live.leasedResourceIDs.contains(modelResourceID), resolved.resources.count == 4 else {
            throw RangeSourceBunkerError.missingLease(modelResourceID)
        }
        return try resolved.resources.map { resource in
            guard let t = live.textures[resource.id] else { throw RangeSourceBunkerError.missingLease(resource.id) }
            try RangeSuppliedTextureRuntime.validate(t, for: resource)
            return t
        }
    }
    @available(iOS 18.0, macOS 15.0, *)
    private static func validateBeforeProgram(resolved: RangeResolvedSourceBunkerMaterial, modelResourceID: String,
        resources: @MainActor () throws -> LiveResources) throws {
        // No texture snapshot escapes this synchronous scope into the await.
        _ = try handles(resolved: resolved, modelResourceID: modelResourceID, live: resources())
    }
    @available(iOS 18.0, macOS 15.0, *)
    static func makeMaterial(resolved: RangeResolvedSourceBunkerMaterial, modelResourceID:String,
        resources: @escaping @MainActor () throws -> LiveResources,
        library suppliedLibrary:MTLLibrary? = nil) async throws -> CustomMaterial {
        _ = try resolved.variantIdentity(modelResourceID:modelResourceID)
        let uniforms=try RangeSourceBunkerUniforms(resolved.binding)
        try validateBeforeProgram(resolved: resolved, modelResourceID: modelResourceID, resources: resources)
        try Task.checkCancellation()
        guard let library=suppliedLibrary ?? MTLCreateSystemDefaultDevice()?.makeDefaultLibrary() else {
            throw RangeSourceBunkerError.invalid("native-default-library")
        }
        var descriptor=CustomMaterial.Program.Descriptor();descriptor.lightingModel = .lit
        let program=try await CustomMaterial.Program(surfaceShader:.init(named:"opsLaunchRangeSourceBunkerSurfaceV1",in:library),descriptor:descriptor)
        try Task.checkCancellation()
        // The owning loader rechecks its exact generation and live leases here.
        let handles = try handles(resolved: resolved, modelResourceID: modelResourceID, live: resources())
        var material=CustomMaterial(program:program)
        var base=PhysicallyBasedMaterial()
        base.baseColor.texture = .init(handles[0]);base.normal = .init(texture:.init(handles[1]))
        base.roughness = .init(scale:1,texture:.init(handles[2]));base.metallic = .init(scale:0)
        // Height occupies the standard emissive slot; the shader samples it
        // as Non-Color data then explicitly writes emission zero.
        base.emissiveColor.texture = .init(handles[3])
        material.baseColor = .init(base.baseColor);material.normal = .init(base.normal)
        material.roughness = .init(base.roughness);material.metallic = .init(base.metallic)
        material.emissiveColor = .init(base.emissiveColor)
        material.specular = .init(base.specular) // Native default, no source IOR mapping.
        material.faceCulling = .none;material.blending = .opaque
        material.withMutableUniforms(ofType:RangeSourceBunkerUniforms.self,stage:.surfaceShader) { value,_ in value=uniforms }
        return material
    }
}

struct RangeSourceBunkerMeshObservation {
    let mesh:MeshResource
    let authoredVertexBytes,authoredIndexBytes,returnedVertexExtent,returnedIndexExtent:Int
    let vertexSHA256,indexSHA256:String
    let optionalGetterPresent,referenceIdentityRetained:Bool
}

@MainActor
enum RangeSourceBunkerMeshRuntime {
    @available(iOS 18.0, macOS 15.0, *)
    static func makeMesh(frame f:RangeSourceBunkerFrame) async throws -> RangeSourceBunkerMeshObservation {
        // This is an authenticated, unpublished geometry preparation. Map
        // arrival order is independent; the material/publication boundary
        // below the loader requires the complete model-plus-four-map leases.
        try Task.checkCancellation()
        let descriptor=LowLevelMesh.Descriptor(vertexCapacity:f.cornerCount,vertexAttributes:[
            .init(semantic:.position,format:.float3,offset:0),.init(semantic:.normal,format:.float3,offset:16),
            .init(semantic:.tangent,format:.float3,offset:32),.init(semantic:.bitangent,format:.float3,offset:48),
            .init(semantic:.uv0,format:.float2,offset:64),.init(semantic:.uv1,format:.float2,offset:72),
            .init(semantic:.uv2,format:.float4,offset:80),.init(semantic:.uv3,format:.float4,offset:96)
        ],vertexLayouts:[.init(bufferIndex:0,bufferStride:RangeSourceBunkerFrame.vertexStride)],indexCapacity:f.cornerCount,indexType:.uint32)
        let low=try LowLevelMesh(descriptor:descriptor)
        low.withUnsafeMutableBytes(bufferIndex:0) { $0.copyBytes(from:f.vertexData) }
        low.withUnsafeMutableIndices { $0.copyBytes(from:f.indexData) }
        low.parts.append(.init(indexOffset:0,indexCount:f.cornerCount,topology:.triangle,materialIndex:0,bounds:.init(min:f.minimum,max:f.maximum)))
        let mesh=try await MeshResource(from:low)
        try Task.checkCancellation()
        var vb=Data(),ib=Data(),ve=0,ie=0
        low.withUnsafeBytes(bufferIndex:0) { ve=$0.count;vb=Data($0.prefix(f.vertexData.count)) }
        low.withUnsafeIndices { ie=$0.count;ib=Data($0.prefix(f.indexData.count)) }
        guard ve>=f.vertexData.count,ie>=f.indexData.count,vb==f.vertexData,ib==f.indexData else {
            throw RangeSourceBunkerError.invalid("native-frame-buffer-roundtrip")
        }
        return .init(mesh:mesh,authoredVertexBytes:f.vertexData.count,authoredIndexBytes:f.indexData.count,
            returnedVertexExtent:ve,returnedIndexExtent:ie,vertexSHA256:RangeCanonicalWire.sha256Hex(vb),indexSHA256:RangeCanonicalWire.sha256Hex(ib),
            optionalGetterPresent:mesh.lowLevelMesh != nil,referenceIdentityRetained:mesh.lowLevelMesh === low)
    }
}
