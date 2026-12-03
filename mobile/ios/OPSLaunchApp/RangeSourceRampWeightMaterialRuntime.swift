// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
import Metal
import RealityKit
import OPSLaunchRangeRenderSupport

/// Separate scalar transport. No legacy RGBA reader, decoder or import fallback.
@MainActor @available(iOS 18.0, macOS 15.0, *)
enum RangeSourceRampWeightTextureRuntime {
    static func load(resource:RangeBakedResource,package:RangeSourceRampWeightPackage) async throws -> TextureResource {
        let bytes=try package.readPayload(resource:resource,cancelled:{Task.isCancelled})
        return try await makeTexture(resource:resource,validatedData:bytes)
    }
    static func makeTexture(resource:RangeBakedResource,validatedData:Data) async throws -> TextureResource {
        try RangeSourceRampWeightContract.validatePayload(validatedData,resource:resource)
        try Task.checkCancellation()
        let levels=resource.sourceRampWeightMips!.levels.map{ level in
            TextureResource.Contents.MipmapLevel.mip(data:validatedData.subdata(in:Int(level.offsetBytes)..<Int(level.offsetBytes+level.byteCount)),bytesPerRow:Int(level.bytesPerRow))
        }
        let texture=try await TextureResource(dimensions:.dimensions(width:2048,height:2048),format:.raw(pixelFormat:.r16Float),contents:.init(mipmapLevels:levels))
        try Task.checkCancellation();try validate(texture,for:resource)
        return texture
    }
    static func validate(_ t:TextureResource,for r:RangeBakedResource)throws {
        try RangeSourceRampWeightContract.validate(resource:r)
        guard t.width==2048,t.height==2048,t.mipmapLevelCount==12,t.pixelFormat == .r16Float,t.semantic == .raw else {
            throw RangeSourceRampWeightError.invalid("ramp-native-texture-layout")
        }
    }
}

/// One request for Program, all three materials, no partial batch result.
/// No context registers this factory until a genuine descendant is selected.
@MainActor enum RangeSourceRampWeightMaterialRuntime {
    typealias LiveResources=(ticket:RangeSourceRampWeightPreparation.Ticket,textures:[String:TextureResource],leasedResourceIDs:Set<String>)
    @available(iOS 18.0, macOS 15.0, *)
    private static func handles(_ c:RangeResolvedSourceRampWeightCohort,ticket:RangeSourceRampWeightPreparation.Ticket,live:LiveResources)throws->[TextureResource] {
        guard live.ticket==ticket,ticket.identity==c.preparationIdentity,ticket.modelResourceID==c.model.id,
              ticket.materialIDs==c.materialIDs,ticket.dependencyIDs==c.requiredResourceIDs else { throw CancellationError() }
        try c.requireLeases(live.leasedResourceIDs)
        return try c.resources.map { r in
            guard let t=live.textures[r.id] else { throw RangeSourceRampWeightError.invalid("ramp-native-handle-missing") }
            try RangeSourceRampWeightTextureRuntime.validate(t,for:r)
            return t
        }
    }
    @available(iOS 18.0, macOS 15.0, *)
    private static func preflight(_ c:RangeResolvedSourceRampWeightCohort,ticket:RangeSourceRampWeightPreparation.Ticket,live:()throws->LiveResources)throws {
        // This synchronous scope returns no handles into the Program await.
        _ = try handles(c,ticket:ticket,live:live())
    }
    @available(iOS 18.0, macOS 15.0, *)
    static func makeBatch(resolved c:RangeResolvedSourceRampWeightCohort,ticket:RangeSourceRampWeightPreparation.Ticket,
        resources:@escaping @MainActor ()throws->LiveResources,library suppliedLibrary:MTLLibrary?=nil) async throws -> [String:CustomMaterial] {
        try c.requireNativeSlotMapping()
        let uniforms=try c.materials.map{try RangeSourceRampWeightUniforms(binding:$0.sourceRampWeight!)}
        return try await RangeSourceRampWeightBatchBoundary.prepare(preflight:{try preflight(c,ticket:ticket,live:resources)},program:{
            guard let library=suppliedLibrary ?? MTLCreateSystemDefaultDevice()?.makeDefaultLibrary() else { throw RangeSourceRampWeightError.invalid("ramp-default-library") }
            var descriptor=CustomMaterial.Program.Descriptor();descriptor.lightingModel = .lit
            return try await CustomMaterial.Program(surfaceShader:.init(named:"opsLaunchRangeSourceRampWeightSurfaceV1",in:library),descriptor:descriptor)
        },finish:{ program in
            // Weak owning-loader provider must recheck exact ticket, context,
            // generation and live leases now, after the suspension boundary.
            let textures=try handles(c,ticket:ticket,live:resources())
            var batch:[String:CustomMaterial]=[:]
            for i in c.materials.indices {
                var material=CustomMaterial(program:program)
                material.custom.texture = .init(textures[i])
                var base=PhysicallyBasedMaterial()
                base.roughness = .init(scale:Float(bitPattern:c.materials[i].sourceRampWeight!.roughnessBits));base.metallic = .init(scale:0)
                material.roughness = .init(base.roughness);material.metallic = .init(base.metallic)
                material.specular = .init(base.specular)
                material.faceCulling = .none;material.blending = .opaque
                material.withMutableUniforms(ofType:RangeSourceRampWeightUniforms.self,stage:.surfaceShader){ value,_ in value=uniforms[i] }
                batch[c.materials[i].id]=material
            }
            guard Set(batch.keys)==c.materialIDs else { throw RangeSourceRampWeightError.invalid("ramp-incomplete-native-batch") }
            return batch
        })
    }

    /// Mutates only the caller's unpublished template, after checking the
    /// complete hierarchy/name/local-index correspondence. No fallback mapping.
    /// The actual carrier import has not yet qualified these expected paths.
    @available(iOS 18.0, macOS 15.0, *)
    static func applyBatch(_ batch:[String:CustomMaterial],to root:Entity,resolved c:RangeResolvedSourceRampWeightCohort) throws {
        try Task.checkCancellation()
        guard Set(batch.keys)==c.materialIDs else { throw RangeSourceRampWeightError.invalid("ramp-incomplete-native-batch") }
        var visited=Set<ObjectIdentifier>(), observations:[RangeRampSlotObservation]=[]
        var components:[(Entity,ModelComponent,Int)]=[]
        func visit(_ entity:Entity,parent:String)throws {
            guard visited.insert(ObjectIdentifier(entity)).inserted,visited.count<=32,
                  !entity.name.contains("/") else { throw RangeSourceRampWeightError.invalid("ramp-hierarchy-bound") }
            let path=entity.name.isEmpty ? parent:parent+"/"+entity.name
            if let component=entity.components[ModelComponent.self] {
                guard !entity.name.isEmpty,component.materials.count<=8 else { throw RangeSourceRampWeightError.invalid("ramp-component-bound") }
                components.append((entity,component,observations.count))
                for i in component.materials.indices {
                    guard let name=component.materials[i].name,!name.isEmpty else { throw RangeSourceRampWeightError.invalid("ramp-imported-name-missing") }
                    observations.append(.init(path:path,materialName:name,localIndex:i))
                    guard observations.count<=3 else { throw RangeSourceRampWeightError.invalid("ramp-extra-material-row") }
                }
            }
            for child in entity.children { try visit(child,parent:path) }
        }
        try visit(root,parent:"")
        let ids=try RangeSourceRampWeightSlotContract.match(observations,expected:c.slotExpectations)
        try Task.checkCancellation()
        // No failure-prone operation remains after this point. Publication of
        // the whole prepared carrier remains the owning generation's action.
        for (entity,original,start) in components {
            var component=original
            for i in component.materials.indices { component.materials[i]=batch[ids[start+i]]! }
            entity.components.set(component)
        }
    }
}
