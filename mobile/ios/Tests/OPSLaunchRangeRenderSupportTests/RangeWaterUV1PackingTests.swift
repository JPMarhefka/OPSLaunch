import XCTest
@testable import OPSLaunchRangeRenderSupport

final class RangeWaterUV1PackingTests: XCTestCase {
    private func material(_ recipe: String?, _ contract: String?) -> RangeExplicitUV1MaterialContract {
        RangeExplicitUV1MaterialContract(shaderRecipeID: recipe, shaderContractID: contract)
    }

    func testExplicitUV1CarrierPolicyAcceptsWaterAndSurfPairs() {
        XCTAssertTrue(RangeExplicitUV1CarrierPolicy.accepts(
            resourceKind: .model,
            uvNames: ["UV0", "UV1"],
            attributeContract: "water-depth-uv1-x-v1",
            materialContracts: [material(RangeBakedTreeLeafRecipe.coastalWaterV1,
                                         RangeBakedTreeLeafRecipe.coastalWaterContractV1)]))
        XCTAssertTrue(RangeExplicitUV1CarrierPolicy.accepts(
            resourceKind: .model,
            uvNames: ["UV1"],
            attributeContract: "surf-mask-uv1-y-v1",
            materialContracts: [material(RangeBakedTreeLeafRecipe.coastalSurfV1,
                                         RangeBakedTreeLeafRecipe.coastalSurfContractV1)]))
    }

    func testExplicitUV1CarrierPolicyRejectsCrossedOrUnrelatedContracts() {
        let water = material(RangeBakedTreeLeafRecipe.coastalWaterV1,
                             RangeBakedTreeLeafRecipe.coastalWaterContractV1)
        let surf = material(RangeBakedTreeLeafRecipe.coastalSurfV1,
                            RangeBakedTreeLeafRecipe.coastalSurfContractV1)

        XCTAssertFalse(RangeExplicitUV1CarrierPolicy.accepts(
            resourceKind: .model, uvNames: ["UV1"],
            attributeContract: "surf-mask-uv1-y-v1", materialContracts: [water]))
        XCTAssertFalse(RangeExplicitUV1CarrierPolicy.accepts(
            resourceKind: .model, uvNames: ["UV1"],
            attributeContract: "water-depth-uv1-x-v1", materialContracts: [surf]))
        XCTAssertFalse(RangeExplicitUV1CarrierPolicy.accepts(
            resourceKind: .model, uvNames: ["UV0"],
            attributeContract: "surf-mask-uv1-y-v1", materialContracts: [surf]))
        XCTAssertFalse(RangeExplicitUV1CarrierPolicy.accepts(
            resourceKind: .texture, uvNames: ["UV1"],
            attributeContract: "surf-mask-uv1-y-v1", materialContracts: [surf]))
        XCTAssertFalse(RangeExplicitUV1CarrierPolicy.accepts(
            resourceKind: .model, uvNames: ["UV1"],
            attributeContract: "surf-mask-uv1-y-v1", materialContracts: []))
    }

    private func sampleFrame(count: Int = 2) -> RangeWaterUV1VertexFrame {
        let positions = (0..<count).map { index in
            SIMD3<Float>(Float(index) + 0.25, -Float(index), Float(index) * 2)
        }
        let normals = Array(repeating: SIMD3<Float>(0, 1, 0), count: count)
        let tangents = Array(repeating: SIMD3<Float>(1, 0, 0), count: count)
        let bitangents = Array(repeating: SIMD3<Float>(0, 0, 1), count: count)
        let uv0 = (0..<count).map { SIMD2<Float>(Float($0) * 0.25, 0.5) }
        let uv1 = (0..<count).map { SIMD2<Float>(Float($0) * 0.5, 0.75) }
        return RangeWaterUV1VertexFrame(positions: positions, normals: normals,
                                        tangents: tangents, bitangents: bitangents,
                                        uv0: uv0, uv1: uv1)
    }

    func testPackingPreservesFloat32BitsAndCanonicalZeroPadding() throws {
        let frame = sampleFrame()
        let packed = try RangeWaterUV1Packing.pack(frame)

        XCTAssertEqual(packed.vertexData.count, frame.positions.count * RangeWaterUV1Packing.vertexStride)
        XCTAssertEqual(packed.indexData.count, 0)
        XCTAssertTrue(try RangeWaterUV1Packing.validateVertexData(packed.vertexData, against: frame))

        let first = packed.vertexData
        XCTAssertEqual(first[12..<16], Data(repeating: 0, count: 4))
        XCTAssertEqual(first[28..<32], Data(repeating: 0, count: 4))
        XCTAssertEqual(first[44..<48], Data(repeating: 0, count: 4))
        XCTAssertEqual(first[60..<64], Data(repeating: 0, count: 4))
    }

    func testPackingPreservesSignedZeroSubnormalAndSkewedBasisBits() throws {
        let frame = RangeWaterUV1VertexFrame(
            positions: [SIMD3<Float>(-0.0, Float.leastNormalMagnitude / 2, 1.25)],
            normals: [SIMD3<Float>(-0.0, 1.0, -Float.leastNormalMagnitude / 2)],
            tangents: [SIMD3<Float>(0.25, -0.75, 0.038)],
            bitangents: [SIMD3<Float>(-0.25, 0.5, -0.038)],
            uv0: [SIMD2<Float>(-0.0, Float.leastNonzeroMagnitude)],
            uv1: [SIMD2<Float>(0.125, -0.0)])

        let packed = try RangeWaterUV1Packing.pack(frame, indices: [0, 0, 0])
        XCTAssertTrue(try RangeWaterUV1Packing.validateVertexData(packed.vertexData, against: frame))
        XCTAssertEqual(packed.vertexData.withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
        }, Float(-0.0).bitPattern)
        XCTAssertEqual(packed.vertexData.withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self)
        }, (Float.leastNormalMagnitude / 2).bitPattern)
        XCTAssertEqual(packed.vertexData.withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: 24, as: UInt32.self)
        }, (-Float.leastNormalMagnitude / 2).bitPattern)
    }

    func testPackingRejectsMismatchedAttributeCardinality() {
        var frame = sampleFrame()
        frame.uv1.removeLast()

        XCTAssertThrowsError(try RangeWaterUV1Packing.pack(frame)) { error in
            XCTAssertEqual(error as? RangeWaterUV1PackingError, .attributeCardinality)
        }
    }

    func testAliasValidationRejectsConflictingUV1Buffers() {
        let frame = sampleFrame()
        var conflicting = frame.uv1
        conflicting[0].x += 1

        XCTAssertThrowsError(try RangeWaterUV1Packing.validateUV1Aliases([frame.uv1, conflicting])) { error in
            XCTAssertEqual(error as? RangeWaterUV1PackingError, .uv1AliasConflict)
        }
        XCTAssertThrowsError(try RangeWaterUV1Packing.validateUV1Aliases([frame.uv1])) { error in
            XCTAssertEqual(error as? RangeWaterUV1PackingError, .uv1AliasCardinality)
        }
    }

    func testIndexValidationRejectsOutOfRangeAndPreservesSourceOrder() throws {
        let indices: [UInt32] = [2, 0, 1, 1, 2, 0]
        try RangeWaterUV1Packing.validateIndices(indices, vertexCount: 3)
        XCTAssertEqual(RangeWaterUV1Packing.indexData(indices), Data(indices.withUnsafeBytes { Data($0) }))

        XCTAssertThrowsError(try RangeWaterUV1Packing.validateIndices([0, 3, 1], vertexCount: 3)) { error in
            XCTAssertEqual(error as? RangeWaterUV1PackingError, .indexOutOfRange)
        }
    }

    func testIndexValidationRejectsNonTriangleCardinality() {
        XCTAssertThrowsError(try RangeWaterUV1Packing.validateIndices([0, 1], vertexCount: 2)) { error in
            XCTAssertEqual(error as? RangeWaterUV1PackingError, .indexCardinality)
        }
    }

    func testPackingRejectsNonFiniteAttributes() {
        var frame = sampleFrame(count: 1)
        frame.tangents[0].x = .infinity
        XCTAssertThrowsError(try RangeWaterUV1Packing.pack(frame)) { error in
            XCTAssertEqual(error as? RangeWaterUV1PackingError, .nonFiniteAttribute)
        }
        frame = sampleFrame(count: 1)
        frame.uv1[0].y = .nan
        XCTAssertThrowsError(try RangeWaterUV1Packing.pack(frame)) { error in
            XCTAssertEqual(error as? RangeWaterUV1PackingError, .nonFiniteAttribute)
        }
    }

    func testBoundsAreDerivedWithoutNormalizingSourcePositions() throws {
        let frame = sampleFrame()
        let bounds = try RangeWaterUV1Packing.bounds(for: frame.positions)
        XCTAssertEqual(bounds.minimum.x.bitPattern, frame.positions.map(\.x).min()!.bitPattern)
        XCTAssertEqual(bounds.minimum.y.bitPattern, frame.positions.map(\.y).min()!.bitPattern)
        XCTAssertEqual(bounds.maximum.z.bitPattern, frame.positions.map(\.z).max()!.bitPattern)
    }

    func testPreparationDuplicateWaitersReuseAndOneCancellationKeepsOtherLive() {
        var lifecycle = RangeWaterUV1Preparation()
        let first = lifecycle.begin(identity: "water|sha=a", resourceID: "water")!
        let waiterA = lifecycle.registerWaiter(for: first)
        let waiterB = lifecycle.registerWaiter(for: first)
        XCTAssertNotNil(waiterA)
        XCTAssertNotNil(waiterB)
        XCTAssertEqual(lifecycle.begin(identity: "water|sha=a", resourceID: "water"), first)
        XCTAssertTrue(lifecycle.hasWaiters(first))
        XCTAssertFalse(lifecycle.releaseWaiter(for: first, waiter: waiterA!))
        XCTAssertTrue(lifecycle.isCurrent(first))
        XCTAssertTrue(lifecycle.hasWaiters(first))
        XCTAssertTrue(lifecycle.publish(first))
        XCTAssertFalse(lifecycle.releaseWaiter(for: first, waiter: waiterB!))
        XCTAssertTrue(lifecycle.isReady(first))
    }

    func testPreparationLastCancellationRetiresUnpublishedGeneration() {
        var lifecycle = RangeWaterUV1Preparation()
        let first = lifecycle.begin(identity: "water|sha=a", resourceID: "water")!
        let waiter = lifecycle.registerWaiter(for: first)!
        XCTAssertTrue(lifecycle.releaseWaiter(for: first, waiter: waiter))
        XCTAssertFalse(lifecycle.isCurrent(first))

        let second = lifecycle.begin(identity: "water|sha=a", resourceID: "water")!
        XCTAssertNotEqual(first, second)
        XCTAssertTrue(lifecycle.isCurrent(second))
    }

    func testPreparationUnloadInvalidatesOldGenerationAndLateCompletionCannotPublish() {
        var lifecycle = RangeWaterUV1Preparation()
        let first = lifecycle.begin(identity: "water|sha=a", resourceID: "water")!
        _ = lifecycle.registerWaiter(for: first)
        _ = lifecycle.retire(dependingOn: "water")

        let second = lifecycle.begin(identity: "water|sha=a", resourceID: "water")!
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(lifecycle.isCurrent(first))
        XCTAssertTrue(lifecycle.isCurrent(second))
        XCTAssertFalse(lifecycle.publish(first))
        let secondWaiter = lifecycle.registerWaiter(for: second)!
        XCTAssertTrue(lifecycle.publish(second))
        XCTAssertTrue(lifecycle.isReady(second))
        XCTAssertFalse(lifecycle.releaseWaiter(for: second, waiter: secondWaiter))
    }
}
