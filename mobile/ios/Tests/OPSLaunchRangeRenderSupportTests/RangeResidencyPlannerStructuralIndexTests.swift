// SPDX-License-Identifier: AGPL-3.0-or-later
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeResidencyPlannerStructuralIndexTests: XCTestCase {
    func testSharedPrototypeClosureAndFirstChildOwnerRemainProfileExact() throws {
        let manifest = try Self.fixture()
        let sample = RangeCameraSample(
            timeSeconds: 0,
            positionRealityKit: Vector3D(0, 0, 5),
            lookAtRealityKit: Vector3D(0, 0, 0),
            upRealityKit: Vector3D(0, 1, 0),
            verticalFOVDegrees: 60,
            aspect: 1,
            nearMeters: 0.05,
            farMeters: 100,
            viewportHeightPixels: 1000,
            cellIDs: ["fixture-cell"])

        var performancePlanner = try RangeResidencyPlanner(assets: manifest)
        let performance = try performancePlanner.update(
            samples: [sample],
            currentTimeSeconds: 0,
            profileID: "performance",
            residentResourceIDs: [],
            nowSeconds: 0,
            allowCandidateFixedFan: true,
            additionalRequiredResourceIDs: ["shared-model", "turf-stream"])

        // The first authored child owner supplies the conservative parent;
        // the second owner still participates when the shared LOD is closed.
        XCTAssertTrue(performance.requiredResourceIDs.contains("first-parent"))
        XCTAssertFalse(performance.requiredResourceIDs.contains("second-parent"))
        XCTAssertTrue(performance.requiredResourceIDs.contains("shared-performance-map-a"))
        XCTAssertTrue(performance.requiredResourceIDs.contains("shared-performance-map-b"))
        XCTAssertTrue(performance.requiredResourceIDs.contains("turf-performance-map-a"))
        XCTAssertTrue(performance.requiredResourceIDs.contains("turf-performance-map-b"))
        XCTAssertFalse(performance.requiredResourceIDs.contains("turf-balanced-map-a"))
        XCTAssertFalse(performance.requiredResourceIDs.contains("turf-balanced-map-b"))

        var balancedPlanner = try RangeResidencyPlanner(assets: manifest)
        let balanced = try balancedPlanner.update(
            samples: [sample],
            currentTimeSeconds: 0,
            profileID: "balanced",
            residentResourceIDs: [],
            nowSeconds: 0,
            allowCandidateFixedFan: true,
            additionalRequiredResourceIDs: ["shared-model", "turf-stream"])

        // Turf resources map to every variant prototype structurally, while
        // the active profile still chooses only its compatible LOD materials.
        XCTAssertTrue(balanced.requiredResourceIDs.contains("turf-balanced-map-a"))
        XCTAssertTrue(balanced.requiredResourceIDs.contains("turf-balanced-map-b"))
        XCTAssertFalse(balanced.requiredResourceIDs.contains("turf-performance-map-a"))
        XCTAssertFalse(balanced.requiredResourceIDs.contains("turf-performance-map-b"))
        XCTAssertTrue(balanced.requiredResourceIDs.contains("first-parent"))
        XCTAssertTrue(balanced.requiredResourceIDs.contains("shared-model"))
        XCTAssertFalse(balanced.requiredResourceIDs.contains("shared-performance-map-a"))
        XCTAssertFalse(balanced.requiredResourceIDs.contains("shared-performance-map-b"))
    }

    func testCandidateSparseRowsStayExcludedFromOrdinarySeed() throws {
        let manifest = try Self.fixture(includeCandidateSparse: true)
        let sample = RangeCameraSample(
            timeSeconds: 0,
            positionRealityKit: Vector3D(0, 0, 5),
            lookAtRealityKit: Vector3D(0, 0, 0),
            upRealityKit: Vector3D(0, 1, 0),
            verticalFOVDegrees: 60,
            aspect: 1,
            nearMeters: 0.05,
            farMeters: 100,
            viewportHeightPixels: 1000,
            cellIDs: ["fixture-cell"])
        var planner = try RangeResidencyPlanner(assets: manifest)
        let decision = try planner.update(
            samples: [sample], currentTimeSeconds: 0, profileID: "performance",
            residentResourceIDs: [], nowSeconds: 0, allowCandidateFixedFan: false)
        XCTAssertFalse(decision.requiredResourceIDs.contains("sparse-row"))
        XCTAssertFalse(decision.requiredResourceIDs.contains("sparse-stream"))
    }

    private static func fixture(includeCandidateSparse: Bool = false) throws -> RangeBakedAssetManifest {
        let source = Native29RangeSourceContext.fixture(scene: .privateCourseDrivingRange).visualManifest
        let sha = String(repeating: "a", count: 64)
        func model(_ id: String) -> RangeBakedResource {
            RangeBakedResource(id: id, kind: .model, path: "models/\(id).usdz",
                               sha256: sha, residencyGroup: "structural-index",
                               estimatedDecodedBytes: 64, triangleCount: 1)
        }
        func texture(_ id: String) -> RangeBakedResource {
            RangeBakedResource(id: id, kind: .texture, path: "textures/\(id).png",
                               sha256: sha, residencyGroup: "structural-index",
                               estimatedDecodedBytes: 64, width: 1, height: 1,
                               mipLevels: 1, colorSpace: "sRGB", semantic: "baseColor",
                               channels: 4)
        }

        let turfDescriptor = RangeBakedTurfSpatialStreamDescriptor(
            streamPath: "streams/turf.p29points",
            streamSHA256: sha,
            sourceHash: source.source.blendSHA256,
            headerBytes: 13,
            pointCount: 1,
            blockCount: 1,
            blockRecords: 1,
            cellSizeMeters: 1,
            indexDecodedBytes: 48,
            maxBlockDecodedBytes: 48,
            maxResidentBytes: 48,
            gpuBytesPerInstance: 1,
            variantPrototypeIDs: ["0": "turf-a", "1": "turf-b"])
        var resources = [
            model("first-parent"), model("second-parent"), model("partition-child"),
            model("shared-model"), model("turf-a-balanced-model"), model("turf-a-performance-model"),
            model("turf-b-balanced-model"), model("turf-b-performance-model"),
            RangeBakedResource(id: "turf-stream", kind: .turfSpatialStream,
                               path: "streams/turf.p29.json", sha256: sha,
                               residencyGroup: "structural-index", estimatedDecodedBytes: 48,
                               triangleCount: 0, turfSpatial: turfDescriptor),
            texture("shared-performance-map-a"), texture("shared-performance-map-b"),
            texture("turf-balanced-map-a"), texture("turf-performance-map-a"),
            texture("turf-balanced-map-b"), texture("turf-performance-map-b"),
            texture("first-map"), texture("second-map")
        ]

        func material(_ id: String, _ mapID: String) -> RangeBakedMaterial {
            RangeBakedMaterial(id: id, mode: .pbr,
                               mapResourceIDs: ["baseColorResourceID": mapID])
        }
        let firstMaterial = material("first-material", "first-map")
        let secondMaterial = material("second-material", "second-map")
        let sharedMaterialA = material("shared-material-a", "shared-performance-map-a")
        let sharedMaterialB = material("shared-material-b", "shared-performance-map-b")
        let turfBalancedA = material("turf-balanced-material-a", "turf-balanced-map-a")
        let turfPerformanceA = material("turf-performance-material-a", "turf-performance-map-a")
        let turfBalancedB = material("turf-balanced-material-b", "turf-balanced-map-b")
        let turfPerformanceB = material("turf-performance-material-b", "turf-performance-map-b")

        func lod(_ id: String, _ resourceID: String, _ profiles: [String]? = nil) -> RangeBakedLODVariant {
            RangeBakedLODVariant(id: id, resourceID: resourceID, triangleCount: 1,
                                 textureTier: profiles?.first, profileIDs: profiles)
        }
        let firstChild = RangeBakedPartitionedChild(
            resourceID: "partition-child", role: "field-ground-receiver", triangleCount: 1,
            materialIDs: [firstMaterial.id], materialBindingsByImportedKey: ["slot0": firstMaterial.id])
        let secondChild = RangeBakedPartitionedChild(
            resourceID: "partition-child", role: "field-ground-receiver", triangleCount: 1,
            materialIDs: [secondMaterial.id], materialBindingsByImportedKey: ["slot0": secondMaterial.id])
        let boundsMinimum = Vector3D(-2, -2, -2)
        let boundsMaximum = Vector3D(2, 2, 2)
        let prototypes = [
            RangeBakedPrototype(
                id: "first", category: "fixture",
                lods: [lod("first-native", "first-parent", ["performance"])],
                materialBindings: ["slot0": firstMaterial.id], boundsMinimum: boundsMinimum,
                boundsMaximum: boundsMaximum, partitionedChildren: [firstChild]),
            RangeBakedPrototype(
                id: "second", category: "fixture",
                lods: [lod("second-native", "second-parent", ["performance"])],
                materialBindings: ["slot0": secondMaterial.id], boundsMinimum: boundsMinimum,
                boundsMaximum: boundsMaximum, partitionedChildren: [secondChild]),
            RangeBakedPrototype(
                id: "shared-a", category: "fixture",
                lods: [lod("shared-native", "shared-model", ["performance"])],
                materialBindings: ["slot0": sharedMaterialA.id], boundsMinimum: boundsMinimum,
                boundsMaximum: boundsMaximum),
            RangeBakedPrototype(
                id: "shared-b", category: "fixture",
                lods: [lod("shared-native", "shared-model", ["performance"])],
                materialBindings: ["slot0": sharedMaterialB.id], boundsMinimum: boundsMinimum,
                boundsMaximum: boundsMaximum),
            RangeBakedPrototype(
                id: "turf-a", category: "fixture",
                lods: [lod("balanced", "turf-a-balanced-model", ["balanced"]),
                       lod("performance", "turf-a-performance-model", ["performance"])],
                materialBindings: ["slot0": turfBalancedA.id],
                lodMaterialBindings: ["balanced": ["slot0": turfBalancedA.id],
                                      "performance": ["slot0": turfPerformanceA.id]],
                boundsMinimum: boundsMinimum, boundsMaximum: boundsMaximum),
            RangeBakedPrototype(
                id: "turf-b", category: "fixture",
                lods: [lod("balanced", "turf-b-balanced-model", ["balanced"]),
                       lod("performance", "turf-b-performance-model", ["performance"])],
                materialBindings: ["slot0": turfBalancedB.id],
                lodMaterialBindings: ["balanced": ["slot0": turfBalancedB.id],
                                      "performance": ["slot0": turfPerformanceB.id]],
                boundsMinimum: boundsMinimum, boundsMaximum: boundsMaximum)
        ]
        var staticResourceIDs = ["partition-child", "shared-model", "turf-stream"]
        if includeCandidateSparse {
            let sparseRow = RangeBakedTurfSparseLODResource(
                resourceID: "sparse-row", prototypeID: "first", tier: "quality",
                chunkCell: "fixture-cell", triangleCount: 1, vertexCount: 3,
                boundsRK: [-1, -1, -1, 1, 1, 1], uvNames: ["UV1"], heightToneUV1: true,
                candidateOnly: true)
            let sparseDescriptor = RangeBakedTurfSpatialStreamDescriptor(
                streamPath: "streams/sparse.json", streamSHA256: sha,
                sourceHash: source.source.blendSHA256, headerBytes: 0, recordBytes: 0,
                pointCount: 0, blockCount: 0, blockRecords: 0, cellSizeMeters: 1,
                indexDecodedBytes: 1, maxBlockDecodedBytes: 1, maxResidentBytes: 1,
                gpuBytesPerInstance: 0, variantPrototypeIDs: [:], meshOnlySparse: true,
                sparseLODResources: [sparseRow])
            resources.append(model("sparse-row"))
            resources.append(RangeBakedResource(
                id: "sparse-stream", kind: .turfSpatialStream, path: "streams/sparse.json",
                sha256: sha, dependencies: ["sparse-row"], residencyGroup: "structural-index", estimatedDecodedBytes: 1,
                triangleCount: 0, turfSpatial: sparseDescriptor))
            staticResourceIDs += ["sparse-row", "sparse-stream"]
        }
        let cell = RangeBakedCell(
            id: "fixture-cell", boundsMinimum: boundsMinimum, boundsMaximum: boundsMaximum,
            staticResourceIDs: staticResourceIDs, isGlobal: true)
        return RangeBakedAssetManifest(
            sceneID: "structural-index-regression", source: source.source,
            visualCoordinateSystem: "realityKitYUp", metersPerUnit: 1, axisTransformApplied: true,
            resources: resources,
            materials: [firstMaterial, secondMaterial, sharedMaterialA, sharedMaterialB,
                        turfBalancedA, turfPerformanceA, turfBalancedB, turfPerformanceB],
            prototypes: prototypes, cells: [cell], globalCellIDs: [cell.id], profiles: source.profiles,
            cameraPresets: source.cameraPresets, anchorsOPS: source.anchorsOPS,
            physicsScenePath: source.physicsScenePath)
    }
}
