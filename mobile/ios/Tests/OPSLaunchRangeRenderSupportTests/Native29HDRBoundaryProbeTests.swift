// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
import simd
@testable import OPSLaunchRangeRenderSupport

final class Native29HDRBoundaryProbeTests: XCTestCase {
    func testHDRRouteRequiresBaseAndRejectsDuplicatesMalformedAndMixedFamilies() {
        let base = "--opslaunch-hdr-boundary-probe"
        let disable = "--opslaunch-hdr-boundary-probe-disable-hdr"
        let capture = "--opslaunch-hdr-boundary-probe-capture"
        XCTAssertEqual(Native29SourceBaselineLaunchRoute.resolve(arguments: ["app", base]),
                       .hdrBoundaryProbe(disableHDR: false, autoCapture: false))
        XCTAssertEqual(Native29SourceBaselineLaunchRoute.resolve(arguments: ["app", base, disable, capture]),
                       .hdrBoundaryProbe(disableHDR: true, autoCapture: true))
        for args in [[disable], [capture], [base, base], [base, disable, disable],
                     [base + "=bad"], [base, "--opslaunch-source-baseline"],
                     [base, "--opslaunch-native29-raw-geometry"],
                     [base, "--opslaunch-water-uv-probe"]] {
            XCTAssertEqual(Native29SourceBaselineLaunchRoute.resolve(arguments: ["app"] + args),
                           .malformedArguments, args.description)
        }
        XCTAssertEqual(Native29SourceBaselineLaunchRoute.resolve(arguments: ["app"]), .ordinary)
    }

    func testActualProjectionProducesSixDisjointInteriorROIs() throws {
        let projection = perspective(verticalFieldOfView: 45, aspect: 2, near: 0.1, far: 100)
        let cameraWorld = translation(z: 5)
        let combined = try Native29HDRBoundaryProbeLayout.viewProjection(
            callbackProjection: projection, cameraWorldTransform: cameraWorld)
        let rois = try Native29HDRBoundaryProbeLayout.deriveROIs(
            viewProjection: combined, width: 512, height: 256)
        XCTAssertEqual(rois.count, 6)
        XCTAssertEqual(rois.map(\.patch), Native29HDRBoundaryProbePatch.allCases)
        XCTAssertTrue(rois.allSatisfy {
            $0.width == 4 && $0.height == 4 && $0.x >= 0 && $0.y >= 0 &&
                $0.x + $0.width <= 512 && $0.y + $0.height <= 256
        })
        XCTAssertEqual(Set(rois.map(\.x)).count, 6)
    }

    func testReadbackLayoutUses256ByteRowsAndBoundedAggregate() throws {
        let rgba8 = try Native29HDRBoundaryProbeReadbackLayout(bytesPerPixel: 4)
        XCTAssertEqual(rgba8.rowBytes, 256)
        XCTAssertEqual(rgba8.bytesPerROI, 1024)
        XCTAssertEqual(rgba8.totalBytes, 6144)
        XCTAssertEqual(rgba8.offsets, [0, 1024, 2048, 3072, 4096, 5120])

        let rgba32 = try Native29HDRBoundaryProbeReadbackLayout(bytesPerPixel: 16)
        XCTAssertEqual(rgba32.rowBytes, 256)
        XCTAssertEqual(rgba32.bytesPerROI, 1024)
        XCTAssertEqual(rgba32.totalBytes, 6144)

        let rgba16 = try Native29HDRBoundaryProbeReadbackLayout(bytesPerPixel: 8)
        XCTAssertEqual(rgba16.rowBytes, 256)
        XCTAssertEqual(rgba16.bytesPerROI, 1024)
        XCTAssertEqual(rgba16.totalBytes, 6144)
        XCTAssertLessThanOrEqual(3 * rgba32.totalBytes,
                                 Native29HDRBoundaryProbePolicy.aggregateFileLimit)
        XCTAssertFalse(Native29HDRBoundaryProbePolicy.accepts(callbackEvent: 4, acceptedReadbacks: 3))
        XCTAssertTrue(Native29HDRBoundaryProbePolicy.accepts(callbackEvent: 1, acceptedReadbacks: 0))
    }

    func testTypedCaptureRepresentationSupportsXRAndLegacyFormatsWithoutSourcePacking() {
        XCTAssertEqual(Native29HDRBoundaryProbeCapturePolicy.captureBytesPerPixel, 16)
        XCTAssertEqual(
            Native29HDRBoundaryProbeCapturePolicy.captureRepresentation,
            .metalTypedTextureReadRGBA32Float)

        for rawValue in [70, 71, 80, 81, 115, 125, 552, 553] {
            let descriptor = Native29HDRBoundaryProbeCapturePolicy.sourceFormat(rawValue: UInt64(rawValue))
            XCTAssertNotNil(descriptor, "raw format \(rawValue) must use the typed read path")
        }

        let xr = Native29HDRBoundaryProbeCapturePolicy.sourceFormat(rawValue: 553)
        XCTAssertEqual(xr?.label, "bgra10_xr_srgb")
        XCTAssertEqual(xr?.colorEncoding, "Metal typed read; extended-range XR plus sRGB conversion semantics")

        let xrLinear = Native29HDRBoundaryProbeCapturePolicy.sourceFormat(rawValue: 552)
        XCTAssertEqual(xrLinear?.label, "bgra10_xr")
        XCTAssertEqual(xrLinear?.colorEncoding, "Metal typed read; extended-range XR conversion semantics")
        XCTAssertNil(Native29HDRBoundaryProbeCapturePolicy.sourceFormat(rawValue: 999))
    }

    func testTypedFloatCaptureDecodesFiniteNegativeAndAboveUnitValues() throws {
        var data = Data(repeating: 0, count: 32)
        let lanes: [Float] = [-0.5, 0.25, 4.0, .infinity]
        data.replaceSubrange(8..<24, with: lanes.withUnsafeBytes { Data($0) })
        let values = try Native29HDRBoundaryProbeCaptureDecoder.decodeRGBA32Float(data, offset: 8)
        XCTAssertEqual(values.x, -0.5)
        XCTAssertEqual(values.y, 0.25)
        XCTAssertEqual(values.z, 4.0)
        XCTAssertTrue(values.w.isInfinite)
        XCTAssertThrowsError(try Native29HDRBoundaryProbeCaptureDecoder.decodeRGBA32Float(data, offset: 24))
    }

    func testInvalidProjectionAndViewportFailClosed() throws {
        let projection = perspective(verticalFieldOfView: 45, aspect: 2, near: 0.1, far: 100)
        XCTAssertThrowsError(try Native29HDRBoundaryProbeLayout.deriveROIs(
            viewProjection: projection, width: 0, height: 256))
        var invalid = projection
        invalid.columns.0.x = .infinity
        XCTAssertThrowsError(try Native29HDRBoundaryProbeLayout.deriveROIs(
            viewProjection: invalid, width: 512, height: 256))
        XCTAssertThrowsError(try Native29HDRBoundaryProbeReadbackLayout(bytesPerPixel: 0))
    }

    func testRetirementDrainsLateCompletionWithoutPublicationAndIsIdempotent() throws {
        var ledger = Native29HDRBoundaryProbeTicketLedger()
        let ticket = try XCTUnwrap(ledger.reserve())
        ledger.retire()
        XCTAssertFalse(ledger.canPublish(ticket))
        XCTAssertEqual(ledger.complete(ticket, publish: true), .drainedRetired)
        XCTAssertEqual(ledger.pendingCount, 0)
        XCTAssertEqual(ledger.complete(ticket, publish: true), .duplicate)
        XCTAssertEqual(ledger.pendingCount, 0)
    }

    func testNormalTicketCapStopsReservationsButPublishesCurrentTickets() throws {
        var ledger = Native29HDRBoundaryProbeTicketLedger()
        let first = try XCTUnwrap(ledger.reserve())
        let second = try XCTUnwrap(ledger.reserve())
        let third = try XCTUnwrap(ledger.reserve())
        ledger.stopReservations()
        XCTAssertNil(ledger.reserve())
        XCTAssertEqual(ledger.complete(first, publish: true), .published)
        XCTAssertEqual(ledger.complete(second, publish: true), .published)
        XCTAssertEqual(ledger.complete(third, publish: true), .published)
        XCTAssertEqual(ledger.pendingCount, 0)
        XCTAssertFalse(ledger.retired)
    }

    func testDecodeOrWriteFailureDrainsExactlyOnce() throws {
        var ledger = Native29HDRBoundaryProbeTicketLedger()
        let ticket = try XCTUnwrap(ledger.reserve())
        ledger.stopReservations()
        XCTAssertEqual(ledger.complete(ticket, publish: false), .drainedFailure)
        XCTAssertEqual(ledger.complete(ticket, publish: false), .duplicate)
        XCTAssertEqual(ledger.pendingCount, 0)
        XCTAssertNil(ledger.reserve())
    }

    func testSceneReadinessGateReservesOnlyOnceForMultipleQueuedUpdates() throws {
        var gate = Native29HDRBoundaryProbeReadinessGate()
        let generation = try XCTUnwrap(gate.beginWaiting())

        XCTAssertTrue(gate.reserveInstallation(generation: generation, eligible: true))
        XCTAssertFalse(gate.reserveInstallation(generation: generation, eligible: true))
        XCTAssertTrue(gate.installationReserved)
        XCTAssertFalse(gate.waitingForSceneUpdate)
    }

    func testSceneReadinessEligibilityRejectsInvalidWindowAndViewportSignals() {
        XCTAssertFalse(Native29HDRBoundaryProbePolicy.isSceneUpdateEligible(
            windowAttached: false, viewportWidth: 320, viewportHeight: 180))
        XCTAssertFalse(Native29HDRBoundaryProbePolicy.isSceneUpdateEligible(
            windowAttached: true, viewportWidth: 0, viewportHeight: 180))
        XCTAssertFalse(Native29HDRBoundaryProbePolicy.isSceneUpdateEligible(
            windowAttached: true, viewportWidth: 320, viewportHeight: 0))
        XCTAssertFalse(Native29HDRBoundaryProbePolicy.isSceneUpdateEligible(
            windowAttached: true, viewportWidth: .infinity, viewportHeight: 180))
        XCTAssertFalse(Native29HDRBoundaryProbePolicy.isSceneUpdateEligible(
            windowAttached: true, viewportWidth: 320, viewportHeight: .nan))
        XCTAssertTrue(Native29HDRBoundaryProbePolicy.isSceneUpdateEligible(
            windowAttached: true, viewportWidth: 320, viewportHeight: 180))
    }

    func testSceneReadinessGateRejectsCancellationDeadlineStaleAndFailureRetry() throws {
        var cancelled = Native29HDRBoundaryProbeReadinessGate()
        let cancelledGeneration = try XCTUnwrap(cancelled.beginWaiting())
        cancelled.cancel()
        XCTAssertFalse(cancelled.reserveInstallation(
            generation: cancelledGeneration, eligible: true))
        XCTAssertNil(cancelled.beginWaiting())

        var stale = Native29HDRBoundaryProbeReadinessGate()
        let staleGeneration = try XCTUnwrap(stale.beginWaiting())
        stale.invalidateWaiting()
        let currentGeneration = try XCTUnwrap(stale.beginWaiting())
        XCTAssertNotEqual(staleGeneration, currentGeneration)
        XCTAssertFalse(stale.reserveInstallation(
            generation: staleGeneration, eligible: true))
        XCTAssertTrue(stale.reserveInstallation(
            generation: currentGeneration, eligible: true))

        var failed = Native29HDRBoundaryProbeReadinessGate()
        _ = try XCTUnwrap(failed.beginWaiting())
        failed.fail()
        XCTAssertFalse(failed.reserveInstallation(generation: failed.generation, eligible: true))
        XCTAssertNil(failed.beginWaiting())
    }

    private func translation(z: Float) -> simd_float4x4 {
        simd_float4x4(columns: (
            SIMD4<Float>(1, 0, 0, 0),
            SIMD4<Float>(0, 1, 0, 0),
            SIMD4<Float>(0, 0, 1, 0),
            SIMD4<Float>(0, 0, z, 1)))
    }

    private func perspective(verticalFieldOfView degrees: Float,
                             aspect: Float,
                             near: Float,
                             far: Float) -> simd_float4x4 {
        let f = 1 / tan(degrees * .pi / 360)
        return simd_float4x4(columns: (
            SIMD4<Float>(f / aspect, 0, 0, 0),
            SIMD4<Float>(0, f, 0, 0),
            SIMD4<Float>(0, 0, (far + near) / (near - far), -1),
            SIMD4<Float>(0, 0, 2 * far * near / (near - far), 0)))
    }
}
