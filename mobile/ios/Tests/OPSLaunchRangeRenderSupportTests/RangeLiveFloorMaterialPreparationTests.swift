import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeLiveFloorMaterialPreparationTests: XCTestCase {
    private func fixture(_ family: String) throws -> RangeBakedLiveFloorMaterialBinding {
        let url = try XCTUnwrap(Bundle.module.url(forResource: family, withExtension: "json", subdirectory: "LiveFloorFixtures"))
        return try JSONDecoder().decode(RangeBakedLiveFloorMaterialBinding.self, from: Data(contentsOf: url))
    }

    private func mutated(_ family: String, _ change: (inout [String: Any]) -> Void) throws -> RangeBakedLiveFloorMaterialBinding {
        let data = try JSONEncoder().encode(fixture(family))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        change(&object)
        return try JSONDecoder().decode(RangeBakedLiveFloorMaterialBinding.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func bounds(_ binding: RangeBakedLiveFloorMaterialBinding) throws -> [Double] {
        let table = try XCTUnwrap(binding.generatedBoundsNativeByResourceID)
        return try XCTUnwrap(table[try XCTUnwrap(table.keys.sorted().first)])
    }

    // Catches the genuine defect: sand must not request absent turf values.
    func testGenuineBunkerPreparesWithoutTurfParameters() throws {
        let binding = try fixture("bunker")
        XCTAssertTrue(binding.isValid)
        XCTAssertNil(binding.parameters["worldMapping.rotationRadians"])
        XCTAssertNil(binding.parameters["mowingMixFactor"])
        let prepared = try RangeLiveFloorMaterialPreparation(binding: binding, generatedBoundsNative: bounds(binding))
        XCTAssertEqual(prepared.sourceBounds, SIMD4<Float>(121.98788452148438, 3.1734747886657715, 133.46693420410156, 12.361995697021484))
        XCTAssertEqual(prepared.sourceZAndKind, SIMD4<Float>(-0.24224598705768585, 0.36049142479896545, 1, 1))
        XCTAssertEqual(prepared.mapping, SIMD4<Float>(0.82, 0.82, 1, 0))
        XCTAssertEqual(prepared.noise, SIMD4<Float>(24, 4, 0.68, 2))
        XCTAssertEqual(prepared.wave, SIMD4<Float>(3, 7, 2, 3))
        XCTAssertEqual(prepared.roughnessRange, SIMD4<Float>(0.9, 0.999, 0.62, 1))
        XCTAssertEqual(prepared.heightRange, SIMD4<Float>(-0.16, 0.44, 0.64, 1))
        XCTAssertEqual(prepared.bump, SIMD4<Float>(0.35, 0.005, 0.1, 0.1))
        XCTAssertEqual(prepared.flags, SIMD4<Float>(1, 1, 1, 0))
        guard case .sand(let sand) = prepared.family else { return XCTFail("Bunker requires sand preparation") }
        XCTAssertEqual(sand.color0, SIMD4<Float>(0, 0.54, 0.36, 0.18))
        XCTAssertEqual(sand.color1, SIMD4<Float>(1, 0.83, 0.64, 0.38))
        XCTAssertEqual(sand.grain0, SIMD4<Float>(0, 0.62, 0.46, 0.27))
        XCTAssertEqual(sand.grain1, SIMD4<Float>(1, 1, 0.86, 0.64))
        XCTAssertEqual(sand.mix, SIMD4<Float>(0.3, 0.1, 0.28, 0.38))
    }

    func testGenuinePocketBeachKeepsSandValuesAndDistinctFamily() throws {
        let binding = try fixture("pocketBeach")
        XCTAssertTrue(binding.isValid)
        XCTAssertNil(binding.parameters["worldPaletteColor1[0]"])
        let prepared = try RangeLiveFloorMaterialPreparation(binding: binding, generatedBoundsNative: bounds(binding), hasOpacityTexture: true)
        XCTAssertEqual(prepared.sourceBounds, SIMD4<Float>(-72, -257.36651611328125, 430, -130))
        XCTAssertEqual(prepared.sourceZAndKind, SIMD4<Float>(-25, 4.95436954498291, 2, 1))
        XCTAssertEqual(prepared.flags, SIMD4<Float>(1, 1, 1, 1))
        let bunker = try fixture("bunker")
        let bunkerPrepared = try RangeLiveFloorMaterialPreparation(binding: bunker, generatedBoundsNative: bounds(bunker))
        XCTAssertEqual(prepared.family, bunkerPrepared.family)
        XCTAssertEqual(prepared.bump, bunkerPrepared.bump)
    }

    // Literal source values catch swapped range lanes and accidental turf changes.
    func testGenuineTurfRetainsAllConsumedVectors() throws {
        let prepared = try RangeLiveFloorMaterialPreparation(binding: fixture("turf"))
        XCTAssertEqual(prepared.sourceBounds, SIMD4<Float>(-57.57156753540039, -47.728675842285156, -18.288000106811523, 17.420000076293945))
        XCTAssertEqual(prepared.sourceZAndKind, SIMD4<Float>(-0.8780158758163452, 0.0020000000949949026, 0, 1))
        XCTAssertEqual(prepared.mapping.x, 0.44)
        XCTAssertEqual(prepared.mapping.y, 0.44)
        XCTAssertEqual(prepared.mapping.z, 0.9781476, accuracy: 0.00000006)
        XCTAssertEqual(prepared.mapping.w, -0.2079117, accuracy: 0.00000003)
        XCTAssertEqual(prepared.noise, SIMD4<Float>(0.045, 2, 0.55, 2))
        XCTAssertEqual(prepared.wave, SIMD4<Float>(0.02617993950843811, 0, 1, 1))
        XCTAssertEqual(prepared.roughnessRange, SIMD4<Float>(0, 1, 0.6, 0.77))
        XCTAssertEqual(prepared.heightRange, SIMD4<Float>(0.1, 0.45, 0, 1))
        XCTAssertEqual(prepared.bump, SIMD4<Float>(0.55, 0.005, 0.1, 0))
        XCTAssertEqual(prepared.flags, SIMD4<Float>(1, 1, 1, 0))
        guard case .turf(let turf) = prepared.family else { return XCTFail("Turf requires its own fields") }
        XCTAssertEqual(turf.worldMapping.x, 1)
        XCTAssertEqual(turf.worldMapping.y, 1)
        XCTAssertEqual(turf.worldMapping.z, prepared.mapping.z)
        XCTAssertEqual(turf.worldMapping.w, prepared.mapping.w)
        XCTAssertEqual(turf.worldPalette, SIMD4<Float>(0.075, 0.171, 0.039, 1))
        XCTAssertEqual(turf.weights, SIMD4<Float>(0.14, 0.42, 4, 1))
        XCTAssertEqual(turf.scanRange, SIMD4<Float>(0.11, 0.30, 0.46, 1.34))
        XCTAssertEqual(turf.broad0, SIMD4<Float>(0.2, 0.89, 0.92, 0.86))
        XCTAssertEqual(turf.broad1, SIMD4<Float>(0.8, 1.08, 1.06, 1.09))
        XCTAssertEqual(turf.mowing0, SIMD4<Float>(0.2, 0.74, 0.8, 0.72))
        XCTAssertEqual(turf.mowing1, SIMD4<Float>(0.8, 1.24, 1.18, 1.2))
    }

    func testMissingConsumedParametersRejectForBothFamilies() throws {
        for (family, key) in [("bunker", "grainMixFactor"), ("bunker", "bump.strength"), ("turf", "worldMapping.rotationRadians"), ("turf", "fineScanScale")] {
            let binding = try mutated(family) { object in
                var parameters = object["parameters"] as! [String: Any]
                parameters.removeValue(forKey: key); object["parameters"] = parameters
            }
            XCTAssertThrowsError(try RangeLiveFloorMaterialPreparation(binding: binding, generatedBoundsNative: binding.generatedBoundsNativeByResourceID?.values.first), key)
        }
    }

    func testMalformedFamilyRampsAndGeneratedBoundsReject() throws {
        let changes: [(inout [String: Any]) -> Void] = [
            { $0["program"] = ["familyKind": "unknown"] },
            { $0["schemaVersion"] = "unknown" },
            { object in var ramps = object["ramps"] as! [String: Any]; ramps.removeValue(forKey: "colorVariation"); object["ramps"] = ramps },
            { object in var ramps = object["ramps"] as! [String: Any]; ramps["grainColor"] = []; object["ramps"] = ramps }
        ]
        for change in changes {
            let binding = try mutated("bunker", change)
            XCTAssertThrowsError(try RangeLiveFloorMaterialPreparation(binding: binding, generatedBoundsNative: bounds(binding)))
        }
        let binding = try fixture("bunker")
        let invalidBounds: [[Double]?] = [nil, [], [0, 0, 0, 1, 1], [0, 0, 0, 0, 1, 1], [0, 0, 0, 1, 1, .infinity]]
        for invalid in invalidBounds {
            XCTAssertThrowsError(try RangeLiveFloorMaterialPreparation(binding: binding, generatedBoundsNative: invalid))
        }
    }

    func testNonfiniteAndUnrepresentableConsumedValuesReject() throws {
        let original = try fixture("turf")
        for invalid in [Double.nan, Double.infinity, -Double.infinity, Double.greatestFiniteMagnitude] {
            var parameters = original.parameters; parameters["fineScanScale"] = invalid
            let binding = RangeBakedLiveFloorMaterialBinding(
                schemaVersion: original.schemaVersion, sourceHash: original.sourceHash,
                sourceMaterialName: original.sourceMaterialName, recipeID: original.recipeID,
                status: original.status, sourceCoordinateEncoding: original.sourceCoordinateEncoding,
                sourceBoundsNative: original.sourceBoundsNative, ownerCount: original.ownerCount,
                ownerNames: original.ownerNames, imageResourceIDs: original.imageResourceIDs,
                program: original.program, parameters: parameters, ramps: original.ramps)
            XCTAssertThrowsError(try RangeLiveFloorMaterialPreparation(binding: binding))
        }
        let sand = try fixture("bunker")
        XCTAssertThrowsError(try RangeLiveFloorMaterialPreparation(binding: sand, generatedBoundsNative: [0, 0, 0, Double.greatestFiniteMagnitude, 1, 1]))
    }
}
