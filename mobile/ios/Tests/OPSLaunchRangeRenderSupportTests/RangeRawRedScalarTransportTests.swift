// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeRawRedScalarTransportTests: XCTestCase {
    private actor PermitProbe {
        private(set) var bodyStarted = false
        private(set) var allowBodyExit = false

        func markStarted() { bodyStarted = true }
        func allowExit() { allowBodyExit = true }
        func isExitAllowed() -> Bool { allowBodyExit }
        func isStarted() -> Bool { bodyStarted }
    }

    private func scalarResource() -> RangeBakedResource {
        RangeBakedResource(
            id: "scalar-exr",
            kind: .texture,
            path: "textures/scalar.exr",
            sha256: String(repeating: "a", count: 64),
            residencyGroup: "test",
            estimatedDecodedBytes: 1,
            width: 3,
            height: 2,
            mipLevels: 2,
            colorSpace: "Non-Color",
            semantic: "roughness",
            channels: 4)
    }

    func testAllValidatedScalarConsumersSelectDistinctRawRedPolicy() {
        let material = RangeBakedMaterial(
            id: "scalar-consumer",
            mode: .pbr,
            mapResourceIDs: ["roughnessResourceID": "scalar-exr"],
            shaderRecipeID: RangeBakedTreeLeafRecipe.nestedFoliageV1,
            shaderContractID: RangeBakedTreeLeafRecipe.nestedFoliageContractV1)
        let decision = RangeOpenEXRTransportPolicyResolver.resolve(
            resource: scalarResource(), materials: [material])

        XCTAssertEqual(decision.policy, .rawRedScalarV1)
        XCTAssertEqual(decision.scalarConsumerMaterialIDs, ["scalar-consumer"])
        XCTAssertNotEqual(decision.policy.identity,
                          RangeOpenEXRTextureTransportPolicy.rawScalarV1.identity)
        XCTAssertEqual(decision.policy.nativeRedFormatName(pixelBytes: 2), "r16Float")
        XCTAssertEqual(decision.policy.nativeRedFormatName(pixelBytes: 4), "r32Float")
    }

    func testUnknownOrNilRecipeRetainsLegacyRGBAScalarTransport() {
        let scalar = scalarResource()
        let unknown = RangeBakedMaterial(
            id: "unknown-recipe", mode: .pbr,
            mapResourceIDs: ["roughnessResourceID": scalar.id],
            shaderRecipeID: "futureRecipeV9",
            shaderContractID: "futureContractV9")
        let legacy = RangeBakedMaterial(
            id: "legacy", mode: .pbr,
            mapResourceIDs: ["roughnessResourceID": scalar.id])

        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(resource: scalar, materials: [unknown]).policy,
            .rawScalarV1)
        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(resource: scalar, materials: [legacy]).policy,
            .rawScalarV1)
    }

    func testSlotOnlyGenericMaterialKeepsHistoricalSemanticDefault() {
        let scalar = scalarResource()
        let slotOnly = RangeBakedMaterial(
            id: "slot-only-legacy", mode: .pbr,
            slotBindings: ["roughnessResourceID": scalar.id])

        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(resource: scalar, materials: [slotOnly]).policy,
            .semanticImportV1)
    }

    func testSameIDRoughnessAndRGBSlotBindingsStayOnLegacyRoute() {
        let scalar = scalarResource()
        let known = RangeBakedMaterial(
            id: "same-resource", mode: .pbr,
            mapResourceIDs: ["roughnessResourceID": scalar.id],
            shaderRecipeID: RangeBakedTreeLeafRecipe.coastalRockGradeV1,
            shaderContractID: RangeBakedTreeLeafRecipe.coastalRockGradeContractV1,
            slotBindings: ["baseColorResourceID": scalar.id])

        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(resource: scalar, materials: [known]).policy,
            .semanticImportV1)
    }

    func testTypedPreemptionAndUnknownSlotAliasPreventRedTransport() {
        let scalar = scalarResource()
        let typed = RangeBakedMaterial(
            id: "typed-preemption", mode: .pbr,
            mapResourceIDs: ["roughnessResourceID": scalar.id],
            shaderRecipeID: RangeBakedTreeLeafRecipe.nestedFoliageV1,
            shaderContractID: RangeBakedTreeLeafRecipe.nestedFoliageContractV1,
            sourceRoleContract: RangeBakedSourceRoleContract(
                sourceMaterialName: "typed-preemption",
                sourceCaptureSHA256: String(repeating: "b", count: 64)))
        let alias = RangeBakedMaterial(
            id: "unknown-slot", mode: .pbr,
            mapResourceIDs: ["roughnessResourceID": scalar.id],
            shaderRecipeID: RangeBakedTreeLeafRecipe.nestedFoliageV1,
            shaderContractID: RangeBakedTreeLeafRecipe.nestedFoliageContractV1,
            slotBindings: ["typedColorAlias": scalar.id])

        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(resource: scalar, materials: [typed]).policy,
            .rawScalarV1)
        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(resource: scalar, materials: [alias]).policy,
            .semanticImportV1)
    }

    func testMixedOrUnknownScalarConsumerStaysOnExistingRoute() {
        let scalar = scalarResource()
        let validated = RangeBakedMaterial(
            id: "validated", mode: .pbr,
            mapResourceIDs: ["roughnessResourceID": scalar.id])
        let mixed = RangeBakedMaterial(
            id: "mixed", mode: .pbr,
            mapResourceIDs: ["roughnessResourceID": scalar.id,
                             "normalResourceID": scalar.id])
        XCTAssertEqual(
            RangeOpenEXRTransportPolicyResolver.resolve(
                resource: scalar, materials: [validated, mixed]).policy,
            .semanticImportV1)
    }

    func testCompactsExactRedBytesAcrossOddSizedMips() throws {
        let levelZero = Data([
            0x01, 0x02, 0xa0, 0xa1, 0xb0, 0xb1, 0xc0, 0xc1,
            0x03, 0x04, 0xd0, 0xd1, 0xe0, 0xe1, 0xf0, 0xf1,
            0x05, 0x06, 0x10, 0x11, 0x20, 0x21, 0x30, 0x31,
            0x07, 0x08, 0x40, 0x41, 0x50, 0x51, 0x60, 0x61,
            0x09, 0x0a, 0x70, 0x71, 0x80, 0x81, 0x90, 0x91,
            0x0b, 0x0c, 0xa2, 0xa3, 0xb2, 0xb3, 0xc2, 0xc3
        ])
        let levelOne = Data([0x21, 0x22, 0x31, 0x32, 0x41, 0x42, 0x51, 0x52])

        let compactZero = try RangeOpenEXRRuntime.compactRedMipData(
            levelZero, width: 3, height: 2, pixelBytes: 2)
        let compactOne = try RangeOpenEXRRuntime.compactRedMipData(
            levelOne, width: 1, height: 1, pixelBytes: 2)

        XCTAssertEqual(compactZero, Data([
            0x01, 0x02, 0x03, 0x04, 0x05, 0x06,
            0x07, 0x08, 0x09, 0x0a, 0x0b, 0x0c
        ]))
        XCTAssertEqual(compactOne, Data([0x21, 0x22]))
    }

    func testCompactionRejectsWrongLengthAndCheckedCostSeparatesLayout() throws {
        XCTAssertThrowsError(try RangeOpenEXRRuntime.compactRedMipData(
            Data(repeating: 0, count: 7), width: 2, height: 1, pixelBytes: 2))

        let redBytes = try RangeEffectiveResourceCostMap.rawRedMipChainBytes(
            width: 3, height: 5, pixelBytes: 2, mipLevels: 3, resourceID: "red")
        let rgbaBytes = try RangeEffectiveResourceCostMap.rgbaMipChainBytes(
            width: 3, height: 5, pixelBytes: 2, mipLevels: 3, resourceID: "rgba")
        XCTAssertEqual(redBytes, 36)
        XCTAssertEqual(rgbaBytes, 144)
        XCTAssertEqual(rgbaBytes, redBytes * 4)

        let row = RangeBakedResource(
            id: "raw-cost",
            kind: .texture,
            path: "textures/raw-cost.exr",
            sha256: String(repeating: "b", count: 64),
            residencyGroup: "test",
            estimatedDecodedBytes: 1,
            width: 3,
            height: 5,
            mipLevels: 3,
            colorSpace: "Non-Color",
            semantic: "roughness",
            channels: 4)
        let rawCost = try RangeEffectiveResourceCostMap.make(
            resource: row,
            metadata: RangeOpenEXRMetadata(
                width: 3, height: 5, dataWindowMinX: 0, dataWindowMinY: 0,
                pixelBytes: 2, channelKind: RangeOpenEXRRuntime.rgbChannelKind,
                compression: 0, colorInteropID: nil),
            transportPolicy: .rawRedScalarV1)
        XCTAssertEqual(rawCost.nativeStorageLayout, .rawRedScalarV1)
        XCTAssertEqual(rawCost.transportPolicyIdentity,
                       RangeOpenEXRTextureTransportPolicy.rawRedScalarV1.identity)
        XCTAssertEqual(rawCost.nativeLogicalBytes, redBytes)
        XCTAssertNoThrow(try RangeEffectiveResourceCostMap(entries: [row.id: rawCost])
            .validated(against: [row]))
    }

    func testCreationPermitSerializesAndStaleReleaseCannotFreeSuccessor() async throws {
        let gate = RangeNativeTextureCreationPermit()
        let first = try await gate.acquire()
        let secondTask = Task { try await gate.acquire() }
        try await Task.sleep(nanoseconds: 2_000_000)
        XCTAssertFalse(secondTask.isCancelled)
        await gate.release(first)
        let second = try await secondTask.value
        await gate.release(first)
        let thirdTask = Task { try await gate.acquire() }
        try await Task.sleep(nanoseconds: 2_000_000)
        XCTAssertFalse(thirdTask.isCancelled)
        await gate.release(second)
        let third = try await thirdTask.value
        await gate.release(third)
    }

    func testQueuedCancellationDoesNotEnterCreation() async throws {
        let gate = RangeNativeTextureCreationPermit()
        let first = try await gate.acquire()
        let queued = Task { () throws -> Bool in
            do {
                let lease = try await gate.acquire()
                await gate.release(lease)
                return true
            } catch is CancellationError {
                return false
            }
        }
        try await Task.sleep(nanoseconds: 2_000_000)
        queued.cancel()
        let entered = try await queued.value
        XCTAssertFalse(entered)
        await gate.release(first)
        let replacement = try await gate.acquire()
        await gate.release(replacement)
    }

    func testActiveCancellationKeepsPermitUntilBodyUnwinds() async throws {
        let gate = RangeNativeTextureCreationPermit()
        let probe = PermitProbe()
        let active = Task {
            try await gate.withPermit {
                await probe.markStarted()
                while !(await probe.isExitAllowed()) {
                    await Task.yield()
                }
            }
        }

        for _ in 0..<100 {
            if await probe.isStarted() { break }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        let didStart = await probe.isStarted()
        XCTAssertTrue(didStart)
        active.cancel()

        let successor = Task { try await gate.acquire() }
        try await Task.sleep(nanoseconds: 5_000_000)
        XCTAssertFalse(successor.isCancelled)
        await probe.allowExit()
        try await active.value
        let lease = try await successor.value
        await gate.release(lease)
    }
}
