import XCTest
import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeGrassTeeLiveTests: XCTestCase {
    func testRecoveredProgramCarriesObjectAndWorldCoordinateContracts() throws {
        let program = RangeGrassTeeLiveAuthority.sourceProgram

        XCTAssertEqual(program.objectCoordinateEncoding, "native-object-point-q-inverse-v1")
        XCTAssertEqual(program.worldCoordinateEncoding, "native-world-xyz-from-world-position-v1")
        XCTAssertEqual(program.objectMappingScale, SIMD2<Float>(0.48, 0.48))
        XCTAssertEqual(program.objectMappingRotationRadians, Float(0.05235987901687622))
        XCTAssertEqual(program.fineScanScale, 4)
        XCTAssertEqual(program.teeJoinFromRange, SIMD2<Float>(8, 12))
        XCTAssertEqual(program.teeJoinToRange, SIMD2<Float>(0, 1))
        XCTAssertEqual(program.teeJoinColor0, SIMD4<Float>(0.084, 0.188, 0.045, 1))
        XCTAssertEqual(program.teeJoinColor1, SIMD4<Float>(0.075, 0.171, 0.039, 1))
        XCTAssertEqual(program.broadNoiseScale, 0.04500000178813934, accuracy: 0.000000001)
        XCTAssertEqual(program.broadNoiseDetail, 2)
        XCTAssertEqual(program.broadNoiseRoughness, 0.550000011920929, accuracy: 0.000000001)
        XCTAssertEqual(program.broadNoiseLacunarity, 2)
        let semantics = try XCTUnwrap(RangeGrassTeeLiveAuthority.approvedTeeJoinSemantics)
        XCTAssertEqual(semantics.interpolation, .linear)
        XCTAssertTrue(semantics.clamp)
    }

    func testTeeJoinLinearSemanticsPreserveEndpointsInteriorAndExtrapolation() throws {
        let semantics = try XCTUnwrap(RangeGrassTeeJoinSemantics(
            interpolation: .linear, clamp: false))

        XCTAssertEqual(try XCTUnwrap(RangeGrassTeeLiveAuthority.teeJoinFactor(worldX: 8, semantics: semantics)), 0, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(RangeGrassTeeLiveAuthority.teeJoinFactor(worldX: 10, semantics: semantics)), 0.5, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(RangeGrassTeeLiveAuthority.teeJoinFactor(worldX: 12, semantics: semantics)), 1, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(RangeGrassTeeLiveAuthority.teeJoinFactor(worldX: 6, semantics: semantics)), -0.5, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(RangeGrassTeeLiveAuthority.teeJoinFactor(worldX: 14, semantics: semantics)), 1.5, accuracy: 0.000001)

        XCTAssertNil(RangeGrassTeeLiveAuthority.teeJoinPalette(
            worldX: Double.greatestFiniteMagnitude,
            semantics: semantics))
    }

    func testTeeJoinClampAndUnsupportedSemanticsFailClosed() throws {
        let clamped = try XCTUnwrap(RangeGrassTeeJoinSemantics(
            interpolation: .linear, clamp: true))
        XCTAssertEqual(try XCTUnwrap(RangeGrassTeeLiveAuthority.teeJoinFactor(worldX: 6, semantics: clamped)), 0, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(RangeGrassTeeLiveAuthority.teeJoinFactor(worldX: 14, semantics: clamped)), 1, accuracy: 0.000001)

        XCTAssertNil(RangeGrassTeeLiveAuthority.teeJoinFactor(
            worldX: 10,
            semantics: RangeGrassTeeJoinSemantics(interpolation: .stepped, clamp: false, steps: 0)))
        XCTAssertNil(RangeGrassTeeLiveAuthority.teeJoinFactor(worldX: 10, semantics: nil))
    }

    func testSourceCoordinateAndMaterialArithmeticUseCapturedOperators() throws {
        let nativeWorld = RangeGrassTeeLiveAuthority.nativeWorldXYZ(fromRealityKit: Vector3D(1, 2, 3))
        XCTAssertEqual(nativeWorld, Vector3D(-3, -1, 2))

        let micro = RangeGrassTeeLiveAuthority.microCoordinates(fromRealityKit: Vector3D(1, 2, 3))
        XCTAssertEqual(micro.x, -5.6516211, accuracy: 0.00001)
        XCTAssertEqual(micro.y, -2.2188238, accuracy: 0.00001)

        XCTAssertEqual(try XCTUnwrap(RangeGrassTeeLiveAuthority.scan(value: 0.205)), 0.9, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(RangeGrassTeeLiveAuthority.roughness(value: 0.5)), 0.665, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(RangeGrassTeeLiveAuthority.height(value: 0.275)), 0.5, accuracy: 0.000001)
        XCTAssertEqual(try XCTUnwrap(RangeGrassTeeLiveAuthority.ambientOcclusion(sample: 0.5)), 0.79, accuracy: 0.000001)

        let broad = try XCTUnwrap(RangeGrassTeeLiveAuthority.ramp(
            value: 0.5,
            firstPosition: RangeGrassTeeLiveAuthority.sourceProgram.broadTone0Position,
            first: RangeGrassTeeLiveAuthority.sourceProgram.broadTone0,
            secondPosition: RangeGrassTeeLiveAuthority.sourceProgram.broadTone1Position,
            second: RangeGrassTeeLiveAuthority.sourceProgram.broadTone1))
        XCTAssertEqual(broad.x, 0.985, accuracy: 0.00001)
        XCTAssertEqual(broad.y, 0.99, accuracy: 0.00001)
        XCTAssertEqual(broad.z, 0.975, accuracy: 0.00001)
    }

    func testSourceRoleContractRoundTripsOnlyAuthenticatedPins() throws {
        let material = makeMaterial()
        let data = try JSONEncoder().encode(material)
        let decoded = try JSONDecoder().decode(RangeBakedMaterial.self, from: data)
        XCTAssertEqual(decoded.sourceRoleContract?.schemaVersion, "Native29SourceRoleContractV1")
        XCTAssertEqual(decoded.sourceRoleContract?.sourceMaterialName, "Grass_Tee")
        XCTAssertEqual(decoded.sourceRoleContract?.sourceCaptureSHA256,
                       RangeGrassTeeLiveAuthority.sourceCaptureSHA256)
    }

    func testExactSourceOwnerAndMaterialNeedAuthenticatedJoinSemantics() throws {
        let manifest = makeManifest()
        let material = makeMaterial()

        XCTAssertTrue(RangeGrassTeeLiveAuthority.isAdmissible(
            material: material,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: manifest),
            "The exact PC-captured MapRange enum should admit the complete source closure")

        let approved = try XCTUnwrap(RangeGrassTeeLiveAuthority.approvedTeeJoinSemantics)
        XCTAssertTrue(RangeGrassTeeLiveAuthority.isAdmissible(
            material: material,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: manifest,
            teeJoinSemantics: approved))

        let conflictingRecipe = RangeBakedMaterial(
            id: material.id,
            mode: material.mode,
            mapResourceIDs: material.mapResourceIDs,
            shaderProvenance: material.shaderProvenance,
            sourceCoordinateContract: "foreign-typed-recipe")
        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: conflictingRecipe,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: manifest,
            teeJoinSemantics: approved))

        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: material,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: manifest,
            teeJoinSemantics: RangeGrassTeeJoinSemantics(interpolation: .linear, clamp: false)))

        XCTAssertTrue(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: material,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: manifest))
        XCTAssertFalse(RangeAuxiliaryUVTextureLookupPolicy.allows(
            textureLookupAllowed: false,
            material: material,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: manifest,
            teeJoinSemantics: nil))
    }

    func testOwnerFrameAndRoleMismatchesAreRejectedEvenWithApprovedProgram() throws {
        let approved = try XCTUnwrap(RangeGrassTeeLiveAuthority.approvedTeeJoinSemantics)
        let material = makeMaterial()
        let manifest = makeManifest()
        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: material,
            modelResourceID: "another-model",
            manifest: manifest,
            teeJoinSemantics: approved))

        let wrongMaterial = RangeBakedMaterial(
            id: "mat-grass-fairway-0044-sourcepbr-live-domain-v2",
            mode: .pbr,
            mapResourceIDs: material.mapResourceIDs,
            shaderProvenance: material.shaderProvenance)
        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: wrongMaterial,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: manifest,
            teeJoinSemantics: approved))

        var moved = RangeBakedInstance(
            id: RangeGrassTeeLiveAuthority.ownerInstanceID,
            prototypeID: RangeGrassTeeLiveAuthority.prototypeID,
            transformColumnMajor: RangeGrassTeeLiveAuthority.identityTransform,
            lodID: "native")
        moved = RangeBakedInstance(
            id: moved.id,
            prototypeID: moved.prototypeID,
            transformColumnMajor: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 2, 0, 0, 1],
            lodID: moved.lodID)
        let movedManifest = makeManifest(instance: moved)
        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: material,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: movedManifest,
            teeJoinSemantics: approved))

        let duplicateOwner = RangeBakedInstance(
            id: "another-owner",
            prototypeID: RangeGrassTeeLiveAuthority.prototypeID,
            transformColumnMajor: RangeGrassTeeLiveAuthority.identityTransform,
            lodID: "native")
        let duplicateManifest = makeManifest(extraInstances: [duplicateOwner])
        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: material,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: duplicateManifest,
            teeJoinSemantics: approved))
    }

    func testDuplicateConsumedManifestIdentitiesFailClosed() throws {
        let approved = try XCTUnwrap(RangeGrassTeeLiveAuthority.approvedTeeJoinSemantics)
        let material = makeMaterial()
        let duplicateResource = makeResources()[0]
        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: material,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: makeManifest(extraResources: [duplicateResource]),
            teeJoinSemantics: approved))

        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: material,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: makeManifest(extraMaterials: [material]),
            teeJoinSemantics: approved))

        let duplicatePrototype = makeManifest().prototypes[0]
        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: material,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: makeManifest(extraPrototypes: [duplicatePrototype]),
            teeJoinSemantics: approved))
    }

    func testAuthorityContextKeepsStrictAdmissionWithConstantTimeConsumerLookup() throws {
        let material = makeMaterial()
        let context = RangeGrassTeeLiveAuthorityContext(manifest: makeManifest())

        XCTAssertTrue(context.hasTeeConsumer(resourceID: RangeGrassTeeLiveAuthority.modelResourceID))
        XCTAssertTrue(context.admits(resourceID: RangeGrassTeeLiveAuthority.modelResourceID))
        XCTAssertTrue(context.admits(material: material,
                                     modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID))
        XCTAssertFalse(context.admits(material: RangeBakedMaterial(
            id: material.id,
            mode: material.mode,
            mapResourceIDs: material.mapResourceIDs,
            opacityMode: "masked",
            shaderProvenance: material.shaderProvenance,
            sourceRoleContract: material.sourceRoleContract),
                                      modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID))
        XCTAssertTrue(context.admits(resourceID: "unrelated-model"))
        XCTAssertFalse(context.admits(material: material, modelResourceID: "unrelated-model"))
        XCTAssertFalse(context.admits(material: material, modelResourceID: "missing-model"))

        let dangling = RangeGrassTeeLiveAuthorityContext(manifest: makeManifest(includeTeeMaterial: false))
        XCTAssertTrue(dangling.hasTeeConsumer(resourceID: RangeGrassTeeLiveAuthority.modelResourceID))
        XCTAssertFalse(dangling.admits(resourceID: RangeGrassTeeLiveAuthority.modelResourceID))
        XCTAssertFalse(dangling.admits(material: material,
                                      modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID))

        let noTeeConsumer = RangeGrassTeeLiveAuthorityContext(manifest: makeManifest(includeTeeConsumer: false))
        XCTAssertFalse(noTeeConsumer.hasTeeConsumer(resourceID: RangeGrassTeeLiveAuthority.modelResourceID))
        XCTAssertTrue(noTeeConsumer.admits(resourceID: "unrelated-model"))
        XCTAssertFalse(noTeeConsumer.admits(material: material,
                                            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID))

        // A duplicate consumed prototype invalidates the context once; a
        // later warmed cache cannot recover the selected Tee route by ID.
        let duplicate = RangeGrassTeeLiveAuthorityContext(manifest: makeManifest(
            extraPrototypes: [makeManifest().prototypes[0]]))
        XCTAssertTrue(duplicate.hasTeeConsumer(resourceID: RangeGrassTeeLiveAuthority.modelResourceID))
        XCTAssertFalse(duplicate.admits(resourceID: RangeGrassTeeLiveAuthority.modelResourceID))
        XCTAssertFalse(duplicate.admits(material: material,
                                        modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID))
    }

    func testCanonicalAdmissionIgnoresDormantDeclarationAndRejectsUnknownConsumer() throws {
        let dormantResourceID = "model-dormant-field-caster"
        let dormantPrototypeID = "prototype-dormant-field-caster"
        let dormantResource = RangeBakedResource(
            id: dormantResourceID,
            kind: .model,
            path: "models/dormant-field-caster.usdz",
            sha256: String(repeating: "2", count: 64),
            residencyGroup: "pass29-cell",
            estimatedDecodedBytes: 1,
            triangleCount: 108)
        let dormantPrototype = makeTeePrototype(
            id: dormantPrototypeID,
            resourceID: dormantResourceID,
            triangleCount: 108)
        let manifest = makeManifest(
            extraResources: [dormantResource],
            extraPrototypes: [dormantPrototype])
        let context = RangeGrassTeeLiveAuthorityContext(manifest: manifest)
        let material = makeMaterial()

        // The actual Native29 manifest declares two Tee consumers, but the
        // 108-face field-only/caster is a dormant lease/evidence closure. The
        // canonical model remains the only Balanced live3D/native-import
        // witness; the dormant declaration must not invalidate it or create a
        // new unqualified material route.
        XCTAssertTrue(context.admits(resourceID: RangeGrassTeeLiveAuthority.modelResourceID))
        XCTAssertFalse(context.admits(resourceID: dormantResourceID))
        XCTAssertTrue(context.admits(material: material,
                                     modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID))
        XCTAssertFalse(context.admits(material: material,
                                      modelResourceID: dormantResourceID))

        // A shared material ID never broadens admission to another authored
        // Tee consumer. Non-Tee resources intentionally retain their normal
        // path, so put the unknown ID in the manifest to exercise this gate.
        let unknownResourceID = "model-unrelated-tee-consumer"
        let unknownPrototype = RangeBakedPrototype(
            id: "prototype-unrelated-tee-consumer",
            category: "static",
            lods: [RangeBakedLODVariant(id: "native", resourceID: unknownResourceID,
                                        triangleCount: 1, textureTier: "hero4k")],
            materialBindings: ["slot0": RangeGrassTeeLiveAuthority.materialID],
            lodMaterialBindings: ["native": ["slot0": RangeGrassTeeLiveAuthority.materialID]],
            boundsMinimum: Vector3D(-1, -1, -1),
            boundsMaximum: Vector3D(1, 1, 1))
        let unknownResource = RangeBakedResource(
            id: unknownResourceID, kind: .model, path: "models/unknown.usdz",
            sha256: String(repeating: "1", count: 64), residencyGroup: "pass29-cell",
            estimatedDecodedBytes: 1, triangleCount: 1)
        let unknownContext = RangeGrassTeeLiveAuthorityContext(manifest: makeManifest(
            extraResources: [dormantResource, unknownResource],
            extraPrototypes: [dormantPrototype, unknownPrototype]))
        XCTAssertFalse(unknownContext.admits(resourceID: unknownResourceID))
        XCTAssertFalse(unknownContext.admits(material: material,
                                             modelResourceID: unknownResourceID))
    }

    func testOptInPinnedManifestCensusKeepsCanonicalLiveAndDormantCasterClosed() throws {
        guard let path = ProcessInfo.processInfo.environment["OPSLAUNCH_NATIVE29_MANIFEST"],
              !path.isEmpty else {
            throw XCTSkip("set OPSLAUNCH_NATIVE29_MANIFEST for the sealed package census")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let manifest = try JSONDecoder().decode(RangeBakedAssetManifest.self, from: data)
        let teeResources = Set(manifest.prototypes.flatMap { prototype in
            prototype.lods.compactMap { lod in
                let bindings = prototype.lodMaterialBindings[lod.id] ?? prototype.materialBindings
                return bindings.values.contains(RangeGrassTeeLiveAuthority.materialID)
                    ? lod.resourceID : nil
            }
        })
        XCTAssertEqual(teeResources, Set([
            RangeGrassTeeLiveAuthority.modelResourceID,
            "model-prototype-449c69d5b1e485df"
        ]))

        let context = RangeGrassTeeLiveAuthorityContext(manifest: manifest)
        XCTAssertTrue(context.admits(resourceID: RangeGrassTeeLiveAuthority.modelResourceID))
        XCTAssertFalse(context.admits(resourceID: "model-prototype-449c69d5b1e485df"))
        let actualMaterial = try XCTUnwrap(manifest.materials.first {
            $0.id == RangeGrassTeeLiveAuthority.materialID
        })
        XCTAssertFalse(context.admits(material: actualMaterial,
                                      modelResourceID: "model-prototype-449c69d5b1e485df"))
        XCTAssertTrue(manifest.cells.flatMap(\.instances).contains {
            $0.prototypeID == RangeGrassTeeLiveAuthority.prototypeID
        })
        XCTAssertFalse(manifest.cells.flatMap(\.instances).contains {
            $0.prototypeID == "prototype-449c69d5b1e485df"
        })
        let raw = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rawPrototypes = try XCTUnwrap(raw["prototypes"] as? [[String: Any]])
        let dormant = try XCTUnwrap(rawPrototypes.first { $0["id"] as? String == "prototype-449c69d5b1e485df" })
        let dormantLODs = try XCTUnwrap(dormant["lods"] as? [[String: Any]])
        let dormantLOD = try XCTUnwrap(dormantLODs.first { $0["resourceID"] as? String == "model-prototype-449c69d5b1e485df" })
        XCTAssertEqual(dormantLOD["triangleCount"] as? Int, 108)
    }

    func testNativeImportMemoIsGenerationScopedAndRetiresSafely() throws {
        let resourceID = RangeGrassTeeLiveAuthority.modelResourceID
        let first = RangeGrassTeeNativeImportMemoKey(
            resourceID: resourceID,
            rawEntityIdentity: 101,
            generation: 1)
        let replacement = RangeGrassTeeNativeImportMemoKey(
            resourceID: resourceID,
            rawEntityIdentity: 202,
            generation: 2)
        var memo = RangeGrassTeeNativeImportMemo<Bool>()

        // A warmed positive witness cannot cross a raw-entity replacement.
        memo.insert(true, for: first)
        XCTAssertEqual(memo.value(for: first), true)
        XCTAssertNil(memo.value(for: replacement))

        // A cached negative is also reevaluated for the replacement generation.
        memo.insert(false, for: first)
        XCTAssertEqual(memo.value(for: first), false)
        XCTAssertNil(memo.value(for: replacement))
        memo.insert(true, for: replacement)
        XCTAssertEqual(memo.value(for: replacement), true)

        // Retirement removes both old and current witnesses for that resource.
        memo.invalidate(resourceID: resourceID)
        XCTAssertEqual(memo.count, 0)
        XCTAssertNil(memo.value(for: first))
        XCTAssertNil(memo.value(for: replacement))

        // A wrong Tee consumer resource is rejected at the immutable authority
        // context before a native-import memo could be consulted.
        let wrongConsumer = RangeBakedPrototype(
            id: "prototype-wrong-tee-consumer",
            category: "static",
            lods: [RangeBakedLODVariant(
                id: "native",
                resourceID: "model-wrong-tee-consumer",
                triangleCount: 1,
                textureTier: "hero4k")],
            materialBindings: ["slot0": RangeGrassTeeLiveAuthority.materialID],
            lodMaterialBindings: ["native": ["slot0": RangeGrassTeeLiveAuthority.materialID]],
            boundsMinimum: Vector3D(-1, -1, -1),
            boundsMaximum: Vector3D(1, 1, 1))
        let context = RangeGrassTeeLiveAuthorityContext(manifest: makeManifest(
            extraPrototypes: [wrongConsumer]))
        XCTAssertTrue(context.hasTeeConsumer(resourceID: "model-wrong-tee-consumer"))
        XCTAssertFalse(context.admits(resourceID: "model-wrong-tee-consumer"))
    }

    func testMissingOrMismatchedAuthenticatedResourcePinsAreRejected() throws {
        let approved = try XCTUnwrap(RangeGrassTeeLiveAuthority.approvedTeeJoinSemantics)
        let material = makeMaterial()
        let wrongCaptureMaterial = RangeBakedMaterial(
            id: material.id,
            mode: material.mode,
            mapResourceIDs: material.mapResourceIDs,
            shaderProvenance: material.shaderProvenance,
            sourceRoleContract: RangeBakedSourceRoleContract(
                sourceMaterialName: "Grass_Tee",
                sourceCaptureSHA256: String(repeating: "0", count: 64)))
        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: wrongCaptureMaterial,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: makeManifest(),
            teeJoinSemantics: approved))

        let wrongOpacityMaterial = RangeBakedMaterial(
            id: material.id,
            mode: material.mode,
            mapResourceIDs: material.mapResourceIDs,
            opacityMode: "masked",
            shaderProvenance: material.shaderProvenance,
            sourceRoleContract: material.sourceRoleContract)
        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: wrongOpacityMaterial,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: makeManifest(),
            teeJoinSemantics: approved))

        let roleMissing = RangeBakedMaterial(
            id: material.id,
            mode: material.mode,
            mapResourceIDs: material.mapResourceIDs,
            shaderProvenance: material.shaderProvenance)
        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: roleMissing,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: makeManifest(),
            teeJoinSemantics: approved))

        var resources = makeResources()
        resources.removeAll { $0.id == "floor-grass-tee-micro-ao" }
        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: material,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: makeManifest(resources: resources),
            teeJoinSemantics: approved))

        resources = makeResources().map { resource in
            guard resource.id == RangeGrassTeeLiveAuthority.modelResourceID else { return resource }
            return RangeBakedResource(
                id: resource.id,
                kind: resource.kind,
                path: resource.path,
                sha256: String(repeating: "0", count: 64),
                residencyGroup: resource.residencyGroup,
                estimatedDecodedBytes: resource.estimatedDecodedBytes,
                triangleCount: resource.triangleCount)
        }
        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: material,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: makeManifest(resources: resources),
            teeJoinSemantics: approved))

        resources = makeResources().map { resource in
            guard resource.id == "floor-grass-tee-micro-color" else { return resource }
            return RangeBakedResource(
                id: resource.id,
                kind: resource.kind,
                path: resource.path,
                sha256: RangeGrassTeeLiveAuthority.expectedResourceSHA256ByID["floor-grass-tee-micro-ao"]!,
                residencyGroup: resource.residencyGroup,
                estimatedDecodedBytes: resource.estimatedDecodedBytes)
        }
        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: material,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: makeManifest(resources: resources),
            teeJoinSemantics: approved))

        let wrongSourceManifest = RangeBakedAssetManifest(
            sceneID: "tee-test",
            source: RangeBakedSourceReceipt(
                blendSHA256: String(repeating: "0", count: 64),
                assetFileCount: 1,
                assetTotalBytes: 1),
            visualCoordinateSystem: "realityKitYUp",
            metersPerUnit: 1,
            axisTransformApplied: true,
            resources: makeResources(),
            materials: [makeMaterial()],
            prototypes: makeManifest().prototypes,
            cells: makeManifest().cells,
            profiles: [],
            cameraPresets: [],
            anchorsOPS: [],
            physicsScenePath: "physics.json")
        XCTAssertFalse(RangeGrassTeeLiveAuthority.isAdmissible(
            material: material,
            modelResourceID: RangeGrassTeeLiveAuthority.modelResourceID,
            manifest: wrongSourceManifest,
            teeJoinSemantics: approved))
    }

    private func makeMaterial() -> RangeBakedMaterial {
        RangeBakedMaterial(
            id: RangeGrassTeeLiveAuthority.materialID,
            mode: .pbr,
            mapResourceIDs: RangeGrassTeeLiveAuthority.expectedImageMap,
            opacityMode: "opaque",
            shaderProvenance: "Native29:Grass_Tee;floor-micro-macro-v1;source-receipt=grass_tee_serialized_consumer_receipt.json;domain-correction=live-source-pbr-unproved-surface-v2",
            sourceRoleContract: RangeBakedSourceRoleContract(
                sourceMaterialName: "Grass_Tee",
                sourceCaptureSHA256: RangeGrassTeeLiveAuthority.sourceCaptureSHA256))
    }

    private func makeResources() -> [RangeBakedResource] {
        RangeGrassTeeLiveAuthority.expectedResourceSHA256ByID.map { id, sha in
            RangeBakedResource(
                id: id,
                kind: id == RangeGrassTeeLiveAuthority.modelResourceID ? .model : .texture,
                path: id == RangeGrassTeeLiveAuthority.modelResourceID
                    ? RangeGrassTeeLiveAuthority.modelResourcePath
                    : "textures/\(id).bin",
                sha256: sha,
                residencyGroup: id == RangeGrassTeeLiveAuthority.modelResourceID ? "pass29-cell" : "grass-tee-floor-fields",
                estimatedDecodedBytes: 1,
                triangleCount: id == RangeGrassTeeLiveAuthority.modelResourceID ? 28492 : 0,
                auxiliaryUV0: id == RangeGrassTeeLiveAuthority.modelResourceID
                    ? RangeBakedAuxiliaryUV0Contract(
                        sourceTriangleCount: 28492,
                        outputTriangleCount: 28492,
                        sourceMeshbinSHA256: RangeGrassTeeLiveAuthority.meshbinSHA256)
                    : nil,
                uvNames: id == RangeGrassTeeLiveAuthority.modelResourceID ? ["WorldXY", "UV0"] : nil)
        }.sorted { $0.id < $1.id }
    }

    private func makeTeePrototype(id: String,
                                  resourceID: String,
                                  triangleCount: Int) -> RangeBakedPrototype {
        RangeBakedPrototype(
            id: id,
            category: "static",
            lods: [RangeBakedLODVariant(
                id: "native",
                resourceID: resourceID,
                triangleCount: triangleCount,
                textureTier: "hero4k")],
            materialBindings: ["slot0": RangeGrassTeeLiveAuthority.materialID],
            lodMaterialBindings: ["native": ["slot0": RangeGrassTeeLiveAuthority.materialID]],
            boundsMinimum: Vector3D(-26, -0.04, -12),
            boundsMaximum: Vector3D(26, 0.04, 12))
    }

    private func makeManifest(instance: RangeBakedInstance? = nil,
                              resources: [RangeBakedResource]? = nil,
                              extraInstances: [RangeBakedInstance] = [],
                              extraResources: [RangeBakedResource] = [],
                              extraMaterials: [RangeBakedMaterial] = [],
                              extraPrototypes: [RangeBakedPrototype] = [],
                              includeTeeMaterial: Bool = true,
                              includeTeeConsumer: Bool = true) -> RangeBakedAssetManifest {
        let canonicalMaterialBindings: [String: String] = includeTeeConsumer
            ? ["slot0": "mat-grass-rough-0045-sourcepbr-live-domain-v2",
               "slot1": "mat-grass-fairway-0044-sourcepbr-live-domain-v2",
               "slot2": RangeGrassTeeLiveAuthority.materialID]
            : ["slot0": "mat-grass-rough-0045-sourcepbr-live-domain-v2",
               "slot1": "mat-grass-fairway-0044-sourcepbr-live-domain-v2"]
        let prototype = RangeBakedPrototype(
            id: RangeGrassTeeLiveAuthority.prototypeID,
            category: "static",
            lods: [RangeBakedLODVariant(
                id: "native",
                resourceID: RangeGrassTeeLiveAuthority.modelResourceID,
                triangleCount: 28492,
                textureTier: "hero4k")],
            materialBindings: canonicalMaterialBindings,
            lodMaterialBindings: ["native": canonicalMaterialBindings],
            boundsMinimum: Vector3D(-1, -1, -1),
            boundsMaximum: Vector3D(1, 1, 1),
            sourceMeshbinSHA256: RangeGrassTeeLiveAuthority.meshbinSHA256)
        let owner = instance ?? RangeBakedInstance(
            id: RangeGrassTeeLiveAuthority.ownerInstanceID,
            prototypeID: RangeGrassTeeLiveAuthority.prototypeID,
            transformColumnMajor: RangeGrassTeeLiveAuthority.identityTransform,
            lodID: "native")
        let cell = RangeBakedCell(
            id: "tee-test-cell",
            boundsMinimum: Vector3D(-2, -2, -2),
            boundsMaximum: Vector3D(2, 2, 2),
            instances: [owner] + extraInstances)
        return RangeBakedAssetManifest(
            sceneID: "tee-test",
            source: RangeBakedSourceReceipt(
                blendSHA256: RangeGrassTeeLiveAuthority.sourceMasterSHA256,
                assetFileCount: 1,
                assetTotalBytes: 1),
            visualCoordinateSystem: "realityKitYUp",
            metersPerUnit: 1,
            axisTransformApplied: true,
            resources: (resources ?? makeResources()) + extraResources,
            materials: (includeTeeMaterial ? [makeMaterial()] : []) + extraMaterials,
            prototypes: [prototype] + extraPrototypes,
            cells: [cell],
            profiles: [],
            cameraPresets: [],
            anchorsOPS: [],
            physicsScenePath: "physics.json")
    }
}
