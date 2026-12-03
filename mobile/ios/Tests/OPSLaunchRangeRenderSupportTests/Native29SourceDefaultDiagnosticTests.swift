// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import XCTest
@testable import OPSLaunchRangeRenderSupport
import OPSLaunchCore

final class Native29SourceDefaultDiagnosticTests: XCTestCase {
    private let importedSlot = Native29SourceDefaultImportedModelObservation(
        modelEntityCount: 1,
        modelEntityPath: "/0:Prototype",
        modelEntityName: "Prototype",
        materialSlotCount: 1,
        materialSlotNames: ["slot_0000_slot_0__0"],
        materialSlotIndex: 0)

    private func canonicalContext() throws -> (source: Native29RangeSourceContext,
                                                permit: Native29DiagnosticPermit,
                                                authority: Native29SourceDefaultDiagnosticAuthority) {
        guard let packagePath = ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_PACKAGE"] else {
            throw XCTSkip("canonical diagnostic package not supplied")
        }
        let root = URL(fileURLWithPath: packagePath, isDirectory: true)
        let source = try Native29RangeSourceContext.load(rootURL: root)
        let permitData = try Data(contentsOf: root.appendingPathComponent("diagnostic_contract.json"))
        let permit = try JSONDecoder().decode(Native29DiagnosticPermit.self, from: permitData)
        let authority = try Native29SourceDefaultDiagnosticAuthority.prepare(
            manifest: source.visualManifest, source: source, permit: permit)
        return (source, permit, authority)
    }

    func testPinnedSixRecordsRequireTheExactImportedDefaultShape() throws {
        let context = try canonicalContext()
        let authority = context.authority
        XCTAssertEqual(authority.proofs.count, 6)
        XCTAssertEqual(Set(authority.proofs.map(\.prototypeID)).count, 6)

        for proof in authority.proofs {
            XCTAssertTrue(authority.shouldPreserve(
                proof: proof,
                resourceID: proof.resourceID,
                prototypeID: proof.prototypeID,
                lodID: proof.lodID,
                bindings: [:],
                imported: importedSlot))
        }
    }

    func testUnknownEmptyBindingsAndEveryAdmissionBoundaryRemainFailClosed() throws {
        let context = try canonicalContext()
        let authority = context.authority
        let proof = try XCTUnwrap(authority.proofs.first)

        XCTAssertFalse(authority.shouldPreserve(proof: proof, resourceID: "unknown", prototypeID: proof.prototypeID,
                                                lodID: proof.lodID, bindings: [:], imported: importedSlot))
        XCTAssertFalse(authority.shouldPreserve(proof: proof, resourceID: proof.resourceID, prototypeID: proof.prototypeID,
                                                lodID: proof.lodID, bindings: ["slot0": "named-material"], imported: importedSlot))

        for malformed in [
            Native29SourceDefaultImportedModelObservation(modelEntityCount: 2, modelEntityPath: "/0:Prototype", modelEntityName: "Prototype", materialSlotCount: 1, materialSlotNames: ["slot_0000_slot_0__0"], materialSlotIndex: 0),
            Native29SourceDefaultImportedModelObservation(modelEntityCount: 1, modelEntityPath: "/0:Other", modelEntityName: "Prototype", materialSlotCount: 1, materialSlotNames: ["slot_0000_slot_0__0"], materialSlotIndex: 0),
            Native29SourceDefaultImportedModelObservation(modelEntityCount: 1, modelEntityPath: "/0:Prototype", modelEntityName: "Prototype", materialSlotCount: 2, materialSlotNames: ["slot_0000_slot_0__0", "extra"], materialSlotIndex: 0),
            Native29SourceDefaultImportedModelObservation(modelEntityCount: 1, modelEntityPath: "/0:Prototype", modelEntityName: "Prototype", materialSlotCount: 1, materialSlotNames: ["authored"], materialSlotIndex: 0),
            Native29SourceDefaultImportedModelObservation(modelEntityCount: 1, modelEntityPath: "/0:Prototype", modelEntityName: "Prototype", materialSlotCount: 1, materialSlotNames: ["slot_0000_slot_0__0"], materialSlotIndex: 1),
        ] {
            XCTAssertFalse(authority.shouldPreserve(proof: proof, resourceID: proof.resourceID, prototypeID: proof.prototypeID,
                                                    lodID: proof.lodID, bindings: [:], imported: malformed))
        }
    }

    func testAuthorityIdentityIsStableAndDistinctFromEmptyGenericBinding() throws {
        let context = try canonicalContext()
        let authority = context.authority
        XCTAssertFalse(authority.identity.isEmpty)
        XCTAssertTrue(authority.identity.contains("Native29.source-default-diagnostic"))
        XCTAssertTrue(authority.identity.contains(context.source.identity.composite))
        XCTAssertNotEqual(authority.identity, "")
        XCTAssertEqual(Native29SourceDefaultDiagnosticEvidence.pinned.proofs.count, 6)
    }

    func testProductionSignatureFenceDistinguishesPreparedEmptyAuthorities() {
        let identityA = "prepared-authority-A"
        let identityB = "prepared-authority-B"
        let emptyA = Native29SourceDefaultDiagnosticSignatureFence.apply(
            baseSignature: "",
            bindingsAreEmpty: true,
            preparedAuthorityIdentity: identityA)
        let emptyB = Native29SourceDefaultDiagnosticSignatureFence.apply(
            baseSignature: "",
            bindingsAreEmpty: true,
            preparedAuthorityIdentity: identityB)
        let unprepared = Native29SourceDefaultDiagnosticSignatureFence.apply(
            baseSignature: "",
            bindingsAreEmpty: true,
            preparedAuthorityIdentity: nil)

        XCTAssertNotEqual(emptyA, emptyB)
        XCTAssertNotEqual(unprepared, emptyA)
        XCTAssertTrue(emptyA.contains(identityA))
        XCTAssertTrue(unprepared.contains("unprepared"))

        let legacy = "slot=material:mode=pbr:maps=albedo=resource"
        XCTAssertEqual(
            Native29SourceDefaultDiagnosticSignatureFence.apply(
                baseSignature: legacy,
                bindingsAreEmpty: false,
                preparedAuthorityIdentity: identityA),
            legacy)
        XCTAssertEqual(
            Native29SourceDefaultDiagnosticSignatureFence.apply(
                baseSignature: legacy,
                bindingsAreEmpty: false,
                preparedAuthorityIdentity: nil),
            legacy)
    }

    func testMemoHitStillComposesCurrentAuthorityInstallRetireAndReplacement() throws {
        let context = try canonicalContext()
        let signatureContext = Native29MaterialBindingSignatureContext(
            materialsByID: Dictionary(uniqueKeysWithValues: context.source.visualManifest.materials.map { ($0.id, $0) }),
            resourcesByID: Dictionary(uniqueKeysWithValues: context.source.visualManifest.resources.map { ($0.id, $0) }),
            preparedSourceImageGrade: [:],
            preparedSourceNormalMap: [:],
            preparedSourceFourImagePBR: [:],
            preparedMulchLinearDiagnostic: [:],
            preparedSourceBunker: [:],
            preparedSourceFloor: [:])
        var memo = Native29MaterialBindingSignatureMemo(context: signatureContext)
        var lifecycle = Native29SourceDefaultDiagnosticLifecycle()

        let baseBeforeAuthority = memo.baseSignature(bindings: [:], modelResourceID: "model")
        let generationA = lifecycle.install(context.authority)
        let identityA = try XCTUnwrap(lifecycle.currentAuthorityIdentity)
        let installed = Native29MaterialBindingSignatureComposition.applyCurrentAuthorityFence(
            baseSignature: memo.baseSignature(bindings: [:], modelResourceID: "model"),
            bindings: [:],
            preparedAuthorityIdentity: identityA)
        XCTAssertTrue(lifecycle.permitsVariant(generation: generationA, authorityIdentity: identityA))

        _ = lifecycle.retire()
        let retired = Native29MaterialBindingSignatureComposition.applyCurrentAuthorityFence(
            baseSignature: memo.baseSignature(bindings: [:], modelResourceID: "model"),
            bindings: [:],
            preparedAuthorityIdentity: lifecycle.currentAuthorityIdentity)
        XCTAssertFalse(lifecycle.permitsVariant(generation: generationA, authorityIdentity: identityA))

        // Reinstalling the same validated authority is a new lifecycle
        // generation, while the memoized base remains byte-identical.
        let generationB = lifecycle.install(context.authority)
        let identityB = try XCTUnwrap(lifecycle.currentAuthorityIdentity)
        let replaced = Native29MaterialBindingSignatureComposition.applyCurrentAuthorityFence(
            baseSignature: memo.baseSignature(bindings: [:], modelResourceID: "model"),
            bindings: [:],
            preparedAuthorityIdentity: identityB)

        XCTAssertEqual(baseBeforeAuthority, signatureContext.uncachedBaseSignature(bindings: [:], modelResourceID: "model"))
        XCTAssertNotEqual(baseBeforeAuthority, installed)
        XCTAssertNotEqual(installed, retired)
        XCTAssertEqual(installed, replaced)
        XCTAssertTrue(lifecycle.permitsVariant(generation: generationB, authorityIdentity: identityB))
        XCTAssertEqual(memo.stats.misses, 1)
        XCTAssertEqual(memo.stats.hits, 3)
        XCTAssertEqual(memo.stats.entryCount, 1)
    }

    func testCanonicalManifestAndExistingPermitInstallTheAuthority() throws {
        let context = try canonicalContext()
        XCTAssertEqual(context.authority.proofs.count, 6)
        XCTAssertTrue(context.authority.identity.contains(context.source.identity.composite))
    }

    func testPrepareRejectsInvalidPermitAndProtectedResourceReferenceDrift() throws {
        let context = try canonicalContext()
        let proof = try XCTUnwrap(Native29SourceDefaultDiagnosticEvidence.pinned.proofs.first)
        let invalidPermit = Native29DiagnosticPermit(
            pendingSparseRowIDs: context.permit.pendingSparseRowIDs,
            sourceMasterSHA256: String(repeating: "0", count: 64),
            approvedCSHA256: context.permit.approvedCSHA256,
            defaultManifestSHA256: context.permit.defaultManifestSHA256,
            physicsSHA256: context.permit.physicsSHA256,
            runtimeResourceIDs: context.permit.runtimeResourceIDs)
        XCTAssertThrowsError(try Native29SourceDefaultDiagnosticAuthority.prepare(
            manifest: context.source.visualManifest, source: context.source, permit: invalidPermit))

        let extraPrototype = RangeBakedPrototype(
            id: "unrelated-protected-resource",
            category: "diagnostic",
            lods: [RangeBakedLODVariant(id: "native", resourceID: proof.resourceID,
                                        triangleCount: proof.resourceTriangleCount)],
            materialBindings: [:],
            boundsMinimum: Vector3D(0, 0, 0),
            boundsMaximum: Vector3D(1, 1, 1))
        let withExtraPrototype = replacingPrototypes(
            context.source.visualManifest,
            context.source.visualManifest.prototypes + [extraPrototype])
        XCTAssertThrowsError(try Native29SourceDefaultDiagnosticAuthority.prepare(
            manifest: withExtraPrototype, source: context.source, permit: context.permit))

        let original = try XCTUnwrap(context.source.visualManifest.prototypes.first {
            $0.id == proof.prototypeID
        })
        let extraLOD = RangeBakedLODVariant(id: "extra-shared-resource", resourceID: proof.resourceID,
                                            triangleCount: proof.resourceTriangleCount)
        let drifted = RangeBakedPrototype(
            id: original.id,
            category: original.category,
            lods: original.lods + [extraLOD],
            materialBindings: original.materialBindings,
            lodMaterialBindings: original.lodMaterialBindings,
            boundsMinimum: original.boundsMinimum,
            boundsMaximum: original.boundsMaximum,
            sourceMeshbinSHA256: original.sourceMeshbinSHA256,
            fixedFan: original.fixedFan,
            partitionedChildren: original.partitionedChildren)
        let withExtraLOD = replacingPrototypes(
            context.source.visualManifest,
            context.source.visualManifest.prototypes.map { $0.id == original.id ? drifted : $0 })
        XCTAssertThrowsError(try Native29SourceDefaultDiagnosticAuthority.prepare(
            manifest: withExtraLOD, source: context.source, permit: context.permit))
    }

    func testLifecycleRetirementRejectsPreviouslyPublishedVariant() throws {
        let context = try canonicalContext()
        var lifecycle = Native29SourceDefaultDiagnosticLifecycle()
        let generation = lifecycle.install(context.authority)
        let identity = try XCTUnwrap(lifecycle.currentAuthorityIdentity)
        XCTAssertTrue(lifecycle.permitsVariant(generation: generation, authorityIdentity: identity))
        lifecycle.retire()
        XCTAssertNil(lifecycle.currentAuthorityIdentity)
        XCTAssertFalse(lifecycle.permitsVariant(generation: generation, authorityIdentity: identity))
    }

    private func replacingPrototypes(_ manifest: RangeBakedAssetManifest,
                                     _ prototypes: [RangeBakedPrototype]) -> RangeBakedAssetManifest {
        RangeBakedAssetManifest(
            schemaVersion: manifest.schemaVersion,
            sceneID: manifest.sceneID,
            source: manifest.source,
            nativeToOPSCalibration: manifest.nativeToOPSCalibration,
            visualCoordinateSystem: manifest.visualCoordinateSystem,
            metersPerUnit: manifest.metersPerUnit,
            axisTransformApplied: manifest.axisTransformApplied,
            resources: manifest.resources,
            materials: manifest.materials,
            prototypes: prototypes,
            cells: manifest.cells,
            globalCellIDs: manifest.globalCellIDs,
            profiles: manifest.profiles,
            cameraPresets: manifest.cameraPresets,
            anchorsOPS: manifest.anchorsOPS,
            physicsScenePath: manifest.physicsScenePath,
            attribution: manifest.attribution,
            lighting: manifest.lighting,
            roleScopedShadowSelection: manifest.roleScopedShadowSelection,
            wholeCandidateReconciliationV28: manifest.wholeCandidateReconciliationV28)
    }
}
#endif
