// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import OPSLaunchRangeRenderSupport

final class Native29MaterialBindingSignatureCacheTests: XCTestCase {
    private struct ReplayTuple {
        let modelResourceID: String
        let bindings: [String: String]
    }

    private func resource(_ id: String, sha: String = String(repeating: "a", count: 64)) -> RangeBakedResource {
        RangeBakedResource(
            id: id,
            kind: .texture,
            path: "textures/\(id).bin",
            sha256: sha,
            residencyGroup: "signature-cache-test",
            estimatedDecodedBytes: 16,
            colorSpace: "Non-Color",
            semantic: "baseColor",
            channels: 4,
            format: "RGBA8")
    }

    private func context(resourceSHA: String = String(repeating: "a", count: 64)) -> Native29MaterialBindingSignatureContext {
        let materials = [
            "mat-a": RangeBakedMaterial(
                id: "mat-a",
                mode: .pbr,
                mapResourceIDs: ["baseColor": "tex-a"],
                scalarParameters: ["roughness": 0.25],
                textureCoordinates: ["baseColor": RangeBakedTextureCoordinateContract(
                    uvIndex: 0,
                    uvName: "UV0",
                    scale: [1, 1],
                    offset: [0, 0],
                    rotationRadians: 0)]),
            "mat-β": RangeBakedMaterial(
                id: "mat-β",
                mode: .pbr,
                mapResourceIDs: ["baseColor": "tex-b"],
                scalarParameters: ["roughness": 0.5])
        ]
        return Native29MaterialBindingSignatureContext(
            materialsByID: materials,
            resourcesByID: [
                "tex-a": resource("tex-a", sha: resourceSHA),
                "tex-b": resource("tex-b", sha: String(repeating: "b", count: 64))
            ],
            preparedSourceImageGrade: [:],
            preparedSourceNormalMap: [:],
            preparedSourceFourImagePBR: [:],
            preparedMulchLinearDiagnostic: [:],
            preparedSourceBunker: [:],
            preparedSourceFloor: [:])
    }

    private func replacingMaterial(
        _ material: RangeBakedMaterial,
        scalarParameters: [String: Double]? = nil,
        textureCoordinates: [String: RangeBakedTextureCoordinateContract]? = nil,
        sourceNormalMap: RangeSourceNormalMapBinding? = nil) -> RangeBakedMaterial {
        RangeBakedMaterial(
            id: material.id,
            mode: material.mode,
            mapResourceIDs: material.mapResourceIDs,
            scalarParameters: scalarParameters ?? material.scalarParameters,
            opacityMode: material.opacityMode,
            doubleSided: material.doubleSided,
            textureCoordinates: textureCoordinates ?? material.textureCoordinates,
            shaderRecipeID: material.shaderRecipeID,
            shaderContractID: material.shaderContractID,
            slotBindings: material.slotBindings,
            shaderProvenance: material.shaderProvenance,
            sourceRoleContract: material.sourceRoleContract,
            grassField: material.grassField,
            floorField: material.floorField,
            floorLive: material.floorLive,
            sourceMaterialRandomInvariant: material.sourceMaterialRandomInvariant,
            sourceCoordinateContract: material.sourceCoordinateContract,
            sourceImageGrade: material.sourceImageGrade,
            sourceGeneratedConstantBump: material.sourceGeneratedConstantBump,
            sourceNormalMap: sourceNormalMap ?? material.sourceNormalMap,
            sourceFourImagePBR: material.sourceFourImagePBR,
            mulchLinearDiagnostic: material.mulchLinearDiagnostic,
            sourceBunker: material.sourceBunker,
            sourceRampWeight: material.sourceRampWeight,
            sourceFloor: material.sourceFloor)
    }

    private func replacingMaterial(
        in context: Native29MaterialBindingSignatureContext,
        _ material: RangeBakedMaterial,
        resource: RangeBakedResource? = nil) -> Native29MaterialBindingSignatureContext {
        var materials = context.materialsByID
        materials[material.id] = material
        var resources = context.resourcesByID
        if let resource { resources[resource.id] = resource }
        return Native29MaterialBindingSignatureContext(
            materialsByID: materials,
            resourcesByID: resources,
            preparedSourceImageGrade: context.preparedSourceImageGrade,
            preparedSourceNormalMap: context.preparedSourceNormalMap,
            preparedSourceFourImagePBR: context.preparedSourceFourImagePBR,
            preparedMulchLinearDiagnostic: context.preparedMulchLinearDiagnostic,
            preparedSourceBunker: context.preparedSourceBunker,
            preparedSourceFloor: context.preparedSourceFloor)
    }

    func testExactUTF8FullBindingTupleCachesOnlyIdenticalModelAndMap() {
        let context = context()
        var memo = Native29MaterialBindingSignatureMemo(context: context)
        let first: [String: String] = ["slot-β": "mat-β", "slot-a": "mat-a"]
        let reordered: [String: String] = ["slot-a": "mat-a", "slot-β": "mat-β"]
        let uncached = context.uncachedBaseSignature(bindings: first, modelResourceID: "model-α")

        XCTAssertEqual(memo.baseSignature(bindings: first, modelResourceID: "model-α"), uncached)
        XCTAssertEqual(memo.baseSignature(bindings: reordered, modelResourceID: "model-α"), uncached)
        // The model ID is deliberately part of the memo key even when this
        // ordinary material tuple does not render it into the legacy bytes.
        // A source-floor tuple does include the model identity; the cache
        // must not broaden the formatter's historical output contract merely
        // to make the key observable here.
        XCTAssertEqual(memo.baseSignature(bindings: first, modelResourceID: "model-β"), uncached)
        XCTAssertEqual(memo.stats.misses, 2)
        XCTAssertEqual(memo.stats.hits, 1)
        XCTAssertEqual(memo.stats.bypasses, 0)
        XCTAssertEqual(memo.stats.entryCount, 2)
    }

    func testContextResourceChangeCannotReuseAnotherLoaderMemo() {
        let contextA = context(resourceSHA: String(repeating: "a", count: 64))
        let contextB = context(resourceSHA: String(repeating: "c", count: 64))
        var memoA = Native29MaterialBindingSignatureMemo(context: contextA)
        var memoB = Native29MaterialBindingSignatureMemo(context: contextB)
        let bindings = ["slot-a": "mat-a"]

        XCTAssertNotEqual(
            memoA.baseSignature(bindings: bindings, modelResourceID: "model"),
            memoB.baseSignature(bindings: bindings, modelResourceID: "model"))
        XCTAssertEqual(memoA.stats.misses, 1)
        XCTAssertEqual(memoB.stats.misses, 1)
        XCTAssertEqual(memoA.stats.hits, 0)
        XCTAssertEqual(memoB.stats.hits, 0)
    }

    func testChangedDecodeUVScalarAndTypedSourceContextCannotReuseMemo() throws {
        let base = context()
        let material = try XCTUnwrap(base.materialsByID["mat-a"])
        let baseBindings = ["slot-a": "mat-a"]
        let uvChanged = replacingMaterial(
            material,
            textureCoordinates: ["baseColor": RangeBakedTextureCoordinateContract(
                uvIndex: 0, uvName: "UV0", scale: [2, 1], offset: [0, 0], rotationRadians: 0)])
        let scalarChanged = replacingMaterial(
            material,
            scalarParameters: ["roughness": 0.75])
        let typedBinding = try JSONDecoder().decode(
            RangeSourceNormalMapBinding.self,
            from: Data(#"{"schemaVersion":1,"strengthBits":1065353216,"uvIndex":0,"framePolicy":"nativeUV0TangentV1","samplerPolicy":"repeatLinearMipLinearAniso4V1"}"#.utf8))
        let typedChanged = replacingMaterial(material, sourceNormalMap: typedBinding)
        let decodedResource = resource("tex-a")
        let decodedChangedResource = RangeBakedResource(
            id: decodedResource.id,
            kind: decodedResource.kind,
            path: "textures/tex-a.png",
            sha256: decodedResource.sha256,
            residencyGroup: decodedResource.residencyGroup,
            estimatedDecodedBytes: 16,
            width: 1,
            height: 1,
            mipLevels: 1,
            colorSpace: "Non-Color",
            semantic: "normal",
            channels: 4,
            format: "image/png",
            textureDecode: RangeTextureDecodePolicy())

        let variants = [
            ("uv", replacingMaterial(in: base, uvChanged)),
            ("scalar", replacingMaterial(in: base, scalarChanged)),
            ("typed", replacingMaterial(in: base, typedChanged)),
            ("decode", replacingMaterial(in: base, material, resource: decodedChangedResource))
        ]
        for (label, changedContext) in variants {
            var originalMemo = Native29MaterialBindingSignatureMemo(context: base)
            var changedMemo = Native29MaterialBindingSignatureMemo(context: changedContext)
            let original = originalMemo.baseSignature(bindings: baseBindings, modelResourceID: "model")
            let changed = changedMemo.baseSignature(bindings: baseBindings, modelResourceID: "model")
            XCTAssertNotEqual(original, changed, label)
            XCTAssertEqual(originalMemo.stats.misses, 1, label)
            XCTAssertEqual(changedMemo.stats.misses, 1, label)
            XCTAssertEqual(originalMemo.stats.hits, 0, label)
            XCTAssertEqual(changedMemo.stats.hits, 0, label)
        }
    }

    func testNegativeZeroAndUnicodeKeysKeepDistinctUTF8Parity() throws {
        let base = context()
        let material = try XCTUnwrap(base.materialsByID["mat-a"])
        let negativeZeroContext = replacingMaterial(
            in: base,
            replacingMaterial(material, scalarParameters: ["roughness": -0.0]))
        var memo = Native29MaterialBindingSignatureMemo(context: negativeZeroContext)
        let composed = "slot-é"
        let decomposed = "slot-e\u{301}"
        let composedBindings = [composed: "mat-a"]
        let decomposedBindings = [decomposed: "mat-a"]

        let negativeZeroComposed = memo.baseSignature(
            bindings: composedBindings,
            modelResourceID: "model-α")
        XCTAssertEqual(
            negativeZeroComposed,
            negativeZeroContext.uncachedBaseSignature(
                bindings: composedBindings,
                modelResourceID: "model-α"))
        XCTAssertNotEqual(
            negativeZeroComposed,
            base.uncachedBaseSignature(
                bindings: composedBindings,
                modelResourceID: "model-α"))

        let negativeZeroDecomposed = memo.baseSignature(
            bindings: decomposedBindings,
            modelResourceID: "model-α")
        XCTAssertEqual(
            negativeZeroDecomposed,
            negativeZeroContext.uncachedBaseSignature(
                bindings: decomposedBindings,
                modelResourceID: "model-α"))
        // Swift String equality uses canonical Unicode equivalence; the
        // production key is intentionally stricter and preserves both UTF-8
        // byte sequences so these tuples cannot alias.
        XCTAssertNotEqual(Data(negativeZeroComposed.utf8), Data(negativeZeroDecomposed.utf8))
        XCTAssertEqual(memo.stats.misses, 2)
        XCTAssertEqual(memo.stats.hits, 0)
        XCTAssertEqual(memo.stats.entryCount, 2)
    }

    func testOversizedEntryFallsBackWithoutTruncationOrRetention() {
        let context = context()
        var memo = Native29MaterialBindingSignatureMemo(context: context)
        let hugeSlot = String(repeating: "λ", count: 70_000)
        let bindings = [hugeSlot: "mat-a"]
        let expected = context.uncachedBaseSignature(bindings: bindings, modelResourceID: "model")

        XCTAssertEqual(memo.baseSignature(bindings: bindings, modelResourceID: "model"), expected)
        XCTAssertEqual(memo.stats.bypasses, 1)
        XCTAssertEqual(memo.stats.entryCount, 0)
        XCTAssertEqual(memo.stats.retainedBytes, 0)
        XCTAssertEqual(memo.baseSignature(bindings: bindings, modelResourceID: "model"), expected)
        XCTAssertEqual(memo.stats.misses, 2)
        XCTAssertEqual(memo.stats.bypasses, 2)
    }

    func testEntryCountBoundBypassesOnlyTheUnretainedTuple() {
        let context = context()
        var memo = Native29MaterialBindingSignatureMemo(context: context)
        let bindings = ["slot-a": "mat-a"]

        for index in 0...Native29MaterialBindingSignatureMemo.maximumEntries {
            _ = memo.baseSignature(bindings: bindings, modelResourceID: "model-\(index)")
        }

        XCTAssertEqual(memo.stats.misses, Native29MaterialBindingSignatureMemo.maximumEntries + 1)
        XCTAssertEqual(memo.stats.hits, 0)
        XCTAssertEqual(memo.stats.entryCount, Native29MaterialBindingSignatureMemo.maximumEntries)
        XCTAssertEqual(memo.stats.bypasses, 1)
        XCTAssertLessThanOrEqual(memo.stats.retainedBytes, Native29MaterialBindingSignatureMemo.maximumAggregateBytes)
    }

    func testAggregateBoundBypassesWithoutPartialSignature() {
        let materials = [
            "mat-a": RangeBakedMaterial(
                id: "mat-a",
                mode: .pbr,
                mapResourceIDs: [:],
                scalarParameters: Dictionary(uniqueKeysWithValues: (0..<900).map { ("scalar-\($0)", Double($0)) }))
        ]
        let context = Native29MaterialBindingSignatureContext(
            materialsByID: materials,
            resourcesByID: [:],
            preparedSourceImageGrade: [:],
            preparedSourceNormalMap: [:],
            preparedSourceFourImagePBR: [:],
            preparedMulchLinearDiagnostic: [:],
            preparedSourceBunker: [:],
            preparedSourceFloor: [:])
        var memo = Native29MaterialBindingSignatureMemo(context: context)
        let bindings = ["slot-a": "mat-a"]
        var firstSignature: String?
        var bypassObserved = false

        for index in 0..<900 {
            let signature = memo.baseSignature(bindings: bindings, modelResourceID: "model-\(index)")
            firstSignature = firstSignature ?? signature
            XCTAssertEqual(signature, context.uncachedBaseSignature(bindings: bindings, modelResourceID: "model-\(index)"))
            bypassObserved = bypassObserved || memo.stats.bypasses > 0
        }

        XCTAssertNotNil(firstSignature)
        XCTAssertTrue(bypassObserved)
        XCTAssertLessThan(memo.stats.entryCount, 900)
        XCTAssertLessThanOrEqual(memo.stats.retainedBytes, Native29MaterialBindingSignatureMemo.maximumAggregateBytes)
    }

    func testActualR65ManifestReplayPairedMemoBenchmark() throws {
        guard let packagePath = ProcessInfo.processInfo.environment["NATIVE29_STATIC_SIGNATURE_BENCHMARK_PACKAGE"] else {
            throw XCTSkip("set NATIVE29_STATIC_SIGNATURE_BENCHMARK_PACKAGE to run the retained R65 manifest replay")
        }
        let packageURL = URL(fileURLWithPath: packagePath, isDirectory: true)
        let manifestURL = packageURL.appendingPathComponent("mobile_manifest.json")
        let manifestData = try Data(contentsOf: manifestURL, options: .mappedIfSafe)
        let manifest = try JSONDecoder().decode(RangeBakedAssetManifest.self, from: manifestData)
        let materialsByID = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        let resourcesByID = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let signatureContext = Native29MaterialBindingSignatureContext(
            materialsByID: materialsByID,
            resourcesByID: resourcesByID,
            preparedSourceImageGrade: [:],
            preparedSourceNormalMap: [:],
            preparedSourceFourImagePBR: [:],
            preparedMulchLinearDiagnostic: [:],
            preparedSourceBunker: [:],
            preparedSourceFloor: [:])
        var tuples: [ReplayTuple] = []
        for prototype in manifest.prototypes {
            for lod in prototype.lods {
                let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
                tuples.append(.init(modelResourceID: lod.resourceID, bindings: bindings))
                for child in prototype.partitionedChildren ?? [] {
                    if let childBindings = child.resolvedMaterialBindings(parentBindings: bindings) {
                        tuples.append(.init(modelResourceID: child.resourceID, bindings: childBindings))
                    }
                }
            }
        }
        XCTAssertGreaterThan(tuples.count, 100)

        func replayUncached() -> [String] {
            tuples.map {
                signatureContext.uncachedBaseSignature(
                    bindings: $0.bindings,
                    modelResourceID: $0.modelResourceID)
            }
        }
        func replayMemo(_ memo: inout Native29MaterialBindingSignatureMemo) -> [String] {
            tuples.map {
                memo.baseSignature(
                    bindings: $0.bindings,
                    modelResourceID: $0.modelResourceID)
            }
        }
        func elapsed(_ body: () -> Void) -> Double {
            let start = DispatchTime.now().uptimeNanoseconds
            body()
            return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000.0
        }

        let baseline = replayUncached()
        var memoAB = Native29MaterialBindingSignatureMemo(context: signatureContext)
        _ = replayMemo(&memoAB) // warmup and populate
        var cachedAB: [String] = []
        let cachedABMilliseconds = elapsed { cachedAB = replayMemo(&memoAB) }
        var uncachedAB: [String] = []
        let uncachedABMilliseconds = elapsed { uncachedAB = replayUncached() }

        var memoBA = Native29MaterialBindingSignatureMemo(context: signatureContext)
        _ = replayMemo(&memoBA) // same warmup in the opposite measured order
        var uncachedBA: [String] = []
        let uncachedBAMilliseconds = elapsed { uncachedBA = replayUncached() }
        var cachedBA: [String] = []
        let cachedBAMilliseconds = elapsed { cachedBA = replayMemo(&memoBA) }

        XCTAssertEqual(cachedAB, baseline)
        XCTAssertEqual(uncachedAB, baseline)
        XCTAssertEqual(cachedBA, baseline)
        XCTAssertEqual(uncachedBA, baseline)
        XCTAssertEqual(memoAB.stats.bypasses, 0)
        XCTAssertEqual(memoBA.stats.bypasses, 0)

        let averageUncached = (uncachedABMilliseconds + uncachedBAMilliseconds) / 2
        let averageCached = (cachedABMilliseconds + cachedBAMilliseconds) / 2
        let replaySpeedup = averageCached > 0 ? averageUncached / averageCached : 0
        let manifestHash = RangeCanonicalWire.sha256Hex(manifestData)
        let typedMaterialCount = manifest.materials.filter {
            $0.sourceImageGrade != nil || $0.sourceGeneratedConstantBump != nil ||
                $0.sourceNormalMap != nil || $0.mulchLinearDiagnostic != nil ||
                $0.sourceBunker != nil || $0.sourceFloor != nil ||
                $0.sourceRampWeight != nil || $0.sourceFourImagePBR != nil
        }.count
        print("Native29 signature replay: manifest=\(manifestHash) materials=\(manifest.materials.count) resources=\(manifest.resources.count) prototypes=\(manifest.prototypes.count) tuples=\(tuples.count) typedMaterials=\(typedMaterialCount) contextPreparedTables=empty (typed identity coverage is explicit gap) uncachedAB_ms=\(uncachedABMilliseconds) cachedAB_ms=\(cachedABMilliseconds) uncachedBA_ms=\(uncachedBAMilliseconds) cachedBA_ms=\(cachedBAMilliseconds) speedup=\(replaySpeedup) memoA_hits=\(memoAB.stats.hits) memoA_misses=\(memoAB.stats.misses) memoA_entries=\(memoAB.stats.entryCount) memoA_bytes=\(memoAB.stats.retainedBytes) memoB_hits=\(memoBA.stats.hits) memoB_misses=\(memoBA.stats.misses) memoB_entries=\(memoBA.stats.entryCount) memoB_bytes=\(memoBA.stats.retainedBytes)")
    }

}
