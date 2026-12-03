#if DEBUG
import Foundation
import XCTest
import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangePorchDiagnosticTests: XCTestCase {
    func testFiniteProfileDomainRejectsBothAdjacentOutsideValues() throws {
        let low=Double(bitPattern:0x4034a15f9564a9fb),high=Double(bitPattern:0x4086b609b34ec6da)
        let lod=RangeBakedLODVariant(id:RangePorchDiagnosticContract.performanceLOD,resourceID:"model",minProjectedPixels:low,maxProjectedPixels:high,triangleCount:108,textureTier:"sourceBaseColor512",profileIDs:["performance"])
        for x in [low,low.nextUp,(low+high)/2,high.nextDown,high] { XCTAssertNoThrow(try RangePorchDiagnosticContract.requireDomain(projectedPixels:x,lod:lod,profileID:"performance")) }
        for x in [low.nextDown,high.nextUp,Double.nan,Double.infinity,-Double.infinity] { XCTAssertThrowsError(try RangePorchDiagnosticContract.requireDomain(projectedPixels:x,lod:lod,profileID:"performance")) }
        for p in ["balanced","quality",""] { XCTAssertThrowsError(try RangePorchDiagnosticContract.requireDomain(projectedPixels:low,lod:lod,profileID:p)) }
    }
    func testExactSingleSlotHasNoLocalZeroOrTraversalFallback() throws {
        let expected=RangePorchSlotObservation(path:"/Prototype",materialName:"slot_0000_Pass23_PorchTimber_0__0",localIndex:0)
        XCTAssertNoThrow(try RangePorchDiagnosticContract.requireSlots([expected],expected:expected))
        for bad in [[],[expected,expected],[.init(path:"/Prototype/slot_0",materialName:expected.materialName,localIndex:0)],[.init(path:expected.path,materialName:"",localIndex:0)],[.init(path:expected.path,materialName:expected.materialName,localIndex:1)]] {
            XCTAssertThrowsError(try RangePorchDiagnosticContract.requireSlots(bad,expected:expected))
        }
    }
    func testSameTeeLabelAndInsideBandCannotAuthorizeDifferentPose() throws {
        // Synthetic cohort exercises the production selection guard. The camera
        // words are the literal retained Tee sample; actual child/poses are
        // independently exercised in the genuine-context replay test.
        let low=Double(bitPattern:0x4034a15f9564a9fb),high=Double(bitPattern:0x4086b609b34ec6da)
        let lod=RangeBakedLODVariant(id:RangePorchDiagnosticContract.performanceLOD,resourceID:"model",minProjectedPixels:low,maxProjectedPixels:high,triangleCount:108,textureTier:"sourceBaseColor512",profileIDs:["performance"])
        let model=RangeBakedResource(id:"model",kind:.model,path:"model.usdz",sha256:String(repeating:"0",count:64),residencyGroup:"test",estimatedDecodedBytes:1)
        let map=RangeBakedResource(id:"map",kind:.texture,path:"map.png",sha256:String(repeating:"1",count:64),residencyGroup:"test",estimatedDecodedBytes:1)
        let material=RangeBakedMaterial(id:"material",mode:.pbr)
        let variant=RangeResolvedPorchVariant(prototypeID:"prototype",profileID:"performance",ownerIDs:["owner"],model:model,texture:map,material:material,lod:lod,slot:.init(path:"/Prototype",materialName:"slot",localIndex:0),preparationIdentity:"TEST-ONLY")
        let cohort=RangeResolvedPorchCohort(variants:[variant])
        let prototype=RangeBakedPrototype(id:"prototype",category:"test",lods:[lod],materialBindings:["slot0":"material"],boundsMinimum:Vector3D(0,0,0),boundsMaximum:Vector3D(1,1,1))
        let owner=RangeBakedInstance(id:"owner",prototypeID:"prototype",transformColumnMajor:[1,0,0,0,0,1,0,0,0,0,1,0,0,0,0,1])
        let good=RangeCameraSample(timeSeconds:0,positionRealityKit:Vector3D(0,1.7000000476837158,17.600000381469727),lookAtRealityKit:Vector3D(0,0.550000011920929,-55),upRealityKit:Vector3D(0,1,0),verticalFOVDegrees:Double(bitPattern:0x4036e52b5ca27b89),aspect:874.0/402.0,nearMeters:0.05,farMeters:2000,viewportHeightPixels:1206,cellIDs:["global-background"],lightBucketID:"sun0",contextAuthority:.staticTee)
        XCTAssertNoThrow(try cohort.requireSelection(instance:owner,prototype:prototype,lod:lod,sample:good,forceSourceHero:false))
        // The independently valid scalar domain cannot rescue changed camera
        // fields bearing the same label. No tolerated pose/FOV/clip drift.
        XCTAssertNoThrow(try RangePorchDiagnosticContract.requireDomain(projectedPixels:(low+high)/2,lod:lod,profileID:"performance"))
        for field in ["position","lookAt","up","fov","near","far","cellIDs","lightBucket","nilLightBucket","signedZero"] {
            let bad=RangeCameraSample(timeSeconds:good.timeSeconds,
                positionRealityKit:field=="position" ? Vector3D(0.1,good.positionRealityKit.y,good.positionRealityKit.z):field=="signedZero" ? Vector3D(-0.0,good.positionRealityKit.y,good.positionRealityKit.z):good.positionRealityKit,
                lookAtRealityKit:field=="lookAt" ? Vector3D(0.1,good.lookAtRealityKit.y,good.lookAtRealityKit.z):good.lookAtRealityKit,
                upRealityKit:field=="up" ? Vector3D(0.1,1,0):good.upRealityKit,
                verticalFOVDegrees:field=="fov" ? good.verticalFOVDegrees.nextUp:good.verticalFOVDegrees,
                aspect:good.aspect,nearMeters:field=="near" ? good.nearMeters.nextUp:good.nearMeters,
                farMeters:field=="far" ? good.farMeters.nextUp:good.farMeters,viewportHeightPixels:good.viewportHeightPixels,
                cellIDs:field=="cellIDs" ? []:good.cellIDs,lightBucketID:field=="lightBucket" ? "unexpected":field=="nilLightBucket" ? nil:good.lightBucketID,contextAuthority:.staticTee)
            XCTAssertThrowsError(try cohort.requireSelection(instance:owner,prototype:prototype,lod:lod,sample:bad,forceSourceHero:false),field)
        }
    }
    func testRetirementInvalidatesOnlyExactDependentTemplatesImmediately() {
        let dependencies:[String:Set<String>] = ["P":["map-P"],"B":["map-B"],"unrelated":["old-Q-map"]]
        XCTAssertEqual(RangePorchDiagnosticContract.retiredVariantSignatures(resourceID:"map-P",modelResourceID:"model",dependenciesBySignature:dependencies),["P"])
        XCTAssertEqual(RangePorchDiagnosticContract.retiredVariantSignatures(resourceID:"map-B",modelResourceID:"model",dependenciesBySignature:dependencies),["B"])
        XCTAssertEqual(RangePorchDiagnosticContract.retiredVariantSignatures(resourceID:"model",modelResourceID:"model",dependenciesBySignature:dependencies),Set(dependencies.keys))
        XCTAssertEqual(RangePorchDiagnosticContract.retiredVariantSignatures(resourceID:"map-absent",modelResourceID:"model",dependenciesBySignature:dependencies),[])
    }
    func testRetirementDuringVerificationRejectsAlreadyLoadedAcquisition() async throws {
        var state=RangePorchLoadGeneration()
        for id in ["model","map"] {
            let ticket=state.ticket(for:id)
            // Models have no texture request token. Both kinds must recheck
            // the shared epoch after asynchronous verification and before the
            // app's already-loaded acquisition path. UIKit execution separate.
            await Task.yield()
            state.retire(id)
            var acquired=false
            do { try state.requireCurrent(ticket);acquired=true } catch {}
            XCTAssertFalse(acquired)
        }
    }
    func testGenerationRetirementRejectsLateModelAndMapCompletion() throws {
        var state=RangePorchLoadGeneration()
        let model=state.ticket(for:"model"),map=state.ticket(for:"map")
        XCTAssertNoThrow(try state.requireCurrent(model));XCTAssertNoThrow(try state.requireCurrent(map))
        let before=state.identity(["model","map"])
        state.retire("map");XCTAssertThrowsError(try state.requireCurrent(map));XCTAssertNoThrow(try state.requireCurrent(model))
        state.retire("model");XCTAssertThrowsError(try state.requireCurrent(model))
        XCTAssertNotEqual(before,state.identity(["model","map"]))
        XCTAssertNoThrow(try state.requireCurrent(state.ticket(for:"map")))
    }
    private func nativeFixture(material: RangeBakedMaterial? = nil) -> RangeResolvedPorchVariant {
        let m = material ?? RangeBakedMaterial(id: "material", mode: .pbr,
            mapResourceIDs: ["baseColorResourceID": "map"],
            scalarParameters: ["Roughness": 0.6100000143051147, "Metallic": 0, "Alpha": 1,
                               "Base Color.r": 0.23749999701976776, "Base Color.g": 0.16625000536441803,
                               "Base Color.b": 0.0949999988079071, "Normal.x": 0, "Normal.y": 0, "Normal.z": 0],
            opacityMode: "opaque")
        return RangeResolvedPorchVariant(prototypeID: "prototype", profileID: "performance", ownerIDs: ["owner"],
            model: .init(id: "model", kind: .model, path: "model.usdz", sha256: String(repeating: "0", count: 64), residencyGroup: "test", estimatedDecodedBytes: 1),
            texture: .init(id: "map", kind: .texture, path: "map.png", sha256: String(repeating: "1", count: 64), residencyGroup: "test", estimatedDecodedBytes: 1),
            material: m, lod: .init(id: RangePorchDiagnosticContract.performanceLOD, resourceID: "model", minProjectedPixels: 1,
                maxProjectedPixels: 2, triangleCount: 1, textureTier: "sourceBaseColor512", profileIDs: ["performance"]),
            slot: .init(path: "/Prototype", materialName: "slot", localIndex: 0), preparationIdentity: "TEST-ONLY")
    }
    func testNativeMaterialInputsPreserveUntintedPBRAndRequireEveryLiveInput() throws {
        let v = nativeFixture()
        let p = try v.nativeMaterialInputs(leasedResourceIDs: v.requiredResourceIDs, availableTextureIDs: ["map"])
        XCTAssertEqual(p.baseColorResourceID, "map")
        XCTAssertEqual(p.baseColorTint, [1, 1, 1, 1])
        XCTAssertEqual(p.roughness.bitPattern, Float(0.6100000143051147).bitPattern)
        XCTAssertEqual(p.metallic.bitPattern, Float(0).bitPattern)
        // The source socket RGB and zero normal catalog values are provenance;
        // no texture tint or native normal assignment is derived from them.
        for id in v.requiredResourceIDs {
            XCTAssertThrowsError(try v.nativeMaterialInputs(leasedResourceIDs: v.requiredResourceIDs.subtracting([id]), availableTextureIDs: ["map"]))
        }
        XCTAssertThrowsError(try v.nativeMaterialInputs(leasedResourceIDs: v.requiredResourceIDs, availableTextureIDs: []))
        XCTAssertThrowsError(try v.nativeMaterialInputs(leasedResourceIDs: v.requiredResourceIDs, availableTextureIDs: ["wrong-profile-map"]))
    }
    func testNativeMaterialInputsRejectAnyOtherMaterialPathBeforeConstruction() throws {
        let v = nativeFixture()
        for mutation in ["mode", "map", "extraNormal", "roughness", "metallic", "alpha", "opacity", "culling", "recipe"] {
            var j = try JSONSerialization.jsonObject(with: JSONEncoder().encode(v.material)) as! [String: Any]
            switch mutation {
            case "mode": j["mode"] = "unlit"
            case "map": j["mapResourceIDs"] = ["baseColorResourceID": "other"]
            case "extraNormal": j["mapResourceIDs"] = ["baseColorResourceID": "map", "normalResourceID": "normal"]
            case "roughness", "metallic", "alpha":
                var scalars = j["scalarParameters"] as! [String: Any]
                scalars[mutation == "roughness" ? "Roughness" : mutation == "metallic" ? "Metallic" : "Alpha"] = 0.5
                j["scalarParameters"] = scalars
            case "opacity": j["opacityMode"] = "blend"
            case "culling": j["doubleSided"] = true
            case "recipe": j["shaderRecipeID"] = "unregistered"
            default: XCTFail("mutation")
            }
            let m = try JSONDecoder().decode(RangeBakedMaterial.self, from: JSONSerialization.data(withJSONObject: j))
            XCTAssertThrowsError(try nativeFixture(material: m).nativeMaterialInputs(leasedResourceIDs: v.requiredResourceIDs, availableTextureIDs: ["map"]), mutation)
        }
    }
}
#endif
