// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import XCTest
@testable import OPSLaunchCore
@testable import OPSLaunchRangeRenderSupport

final class RangeTargetResolutionTests: XCTestCase {
    private let procedural = RangeSceneManifest.privateCourseDrivingRange.targets

    private func target(_ base: RangeTarget, id: String, color: RangeFlagColor? = nil,
                        yards: Int? = nil) throws -> RangeTarget {
        try RangeTarget(id: id, nominalDistanceYards: yards ?? base.nominalDistanceYards,
            flagColor: color ?? base.flagColor, flagPositionMeters: .init(x: 123, y: 45),
            greenRegionID: "destination.green", fringeRegionID: "destination.fringe",
            bunkerRegionIDs: ["destination.bunker1", "destination.bunker2"],
            visualElevationIntent: base.visualElevationIntent, holeCameraPresetID: "destination.hole")
    }

    func testExactIDWinsAndReturnsCompleteDestinationTarget() throws {
        let prior = try XCTUnwrap(procedural.first { $0.flagColor == .blue })
        let exact = try target(prior, id: prior.id, color: .red, yards: 100)
        let semantic = try target(prior, id: "blue")
        XCTAssertEqual(try RangeTargetResolution.resolve(prior: prior, in: [semantic, exact]), exact)
        XCTAssertNotEqual(exact.flagPositionMeters, prior.flagPositionMeters)
        XCTAssertEqual(try RangeTargetResolution.resolve(prior: semantic, in: [exact, semantic]), semantic)
    }

    func testSemanticMatchRequiresBothColorAndNominalDistance() throws {
        let prior = try XCTUnwrap(procedural.first { $0.flagColor == .blue })
        let sameDistance = try target(prior, id: "wrong-color", color: .red)
        let sameColor = try target(prior, id: "wrong-distance", yards: 100)
        XCTAssertNil(try RangeTargetResolution.resolve(prior: prior, in: [sameDistance, sameColor]))
        let match = try target(prior, id: "blue")
        XCTAssertEqual(try RangeTargetResolution.resolve(prior: prior, in: [sameDistance, match, sameColor]), match)
    }

    func testUnknownAndEmptyTargetsDoNotChooseFallbackInsidePolicy() throws {
        let blue = try XCTUnwrap(procedural.first { $0.flagColor == .blue })
        XCTAssertNil(try RangeTargetResolution.resolve(prior: blue, in: []))
        XCTAssertNil(try RangeTargetResolution.resolve(prior: blue, in: [procedural[0]]))
    }

    func testAmbiguousSemanticMatchFailsRegardlessOfOrder() throws {
        let prior = try XCTUnwrap(procedural.first { $0.flagColor == .blue })
        let a = try target(prior, id: "blue-a"), b = try target(prior, id: "blue-b")
        for destinations in [[a, b], [b, a]] {
            XCTAssertThrowsError(try RangeTargetResolution.resolve(prior: prior, in: destinations)) {
                XCTAssertEqual($0 as? RangeTargetResolutionError, .ambiguousSemanticMatch(flagColor: .blue, nominalDistanceYards: 200))
            }
        }
    }

    func testDuplicateExactIDFailsRatherThanUsingSemanticOrFirstTarget() throws {
        let prior = procedural[0]
        let duplicate = try target(prior, id: prior.id, color: .blue, yards: 200)
        XCTAssertThrowsError(try RangeTargetResolution.resolve(prior: prior, in: [prior, duplicate])) {
            XCTAssertEqual($0 as? RangeTargetResolutionError, .ambiguousID(prior.id))
        }
    }

    func testSealedTargetsSurviveFirstContextRequestAndHoleCameraUsesDestinationPose() throws {
        guard let package = ProcessInfo.processInfo.environment["NATIVE29_V72_PACKAGE"] else {
            throw XCTSkip("Sealed Native29 source context not supplied")
        }
        let context = try Native29RangeSourceContext.load(rootURL: URL(fileURLWithPath: package))
        XCTAssertEqual(context.visualManifestSHA256, "12b6303e49dbb9c2b3c60c386b4aad269ac710d74f0e7f644bebb79376f42d2b")
        XCTAssertEqual(context.physicsSHA256, "585fbb1d09e0b82b93f84d85833909c79a481dfd5d053a4697dc2d98104132df")
        let native = context.sceneManifest.targets
        XCTAssertEqual(procedural.count, 5); XCTAssertEqual(native.count, 5)
        for prior in procedural {
            let expected = try XCTUnwrap(native.first { $0.flagColor == prior.flagColor && $0.nominalDistanceYards == prior.nominalDistanceYards })
            let resolved = try XCTUnwrap(RangeTargetResolution.resolve(prior: prior, in: native))
            XCTAssertEqual(resolved, expected, "Destination IDs, coordinates and camera bindings must travel together")
            XCTAssertEqual(try RangeTargetResolution.resolve(prior: resolved, in: procedural), prior)
        }

        let prior = try XCTUnwrap(procedural.first { $0.id == "target.blue.200" })
        // The same policy used by publishLoadedContext is applied before the
        // same source camera composition/request builder used by residency.
        let resolved = try XCTUnwrap(RangeTargetResolution.resolve(prior: prior, in: native))
        XCTAssertEqual(resolved.id, "blue")
        XCTAssertEqual(resolved.flagPositionMeters.x, 180.81089782714844)
        XCTAssertEqual(resolved.flagPositionMeters.y, 27.43199920654297)
        XCTAssertNotEqual(resolved.flagPositionMeters, prior.flagPositionMeters)
        XCTAssertEqual(try RangeTargetResolution.resolve(prior: prior, in: native), resolved,
                       "A later sync of the still-procedural UI target must keep canonical blue")
        let assets = RangeNativeCameraComposition.applying(native: context.sceneManifest, to: context.visualManifest)
        let viewport = try RangeViewport(widthPoints: 874, heightPoints: 402, scale: 3)
        for camera in [RangeSimulationCamera.tee, .overhead, .hole] {
            let samples = try RangeCameraPathBuilder.samples(playback: nil, target: resolved,
                scene: context.sceneManifest, assets: assets, camera: camera, viewport: viewport)
            XCTAssertEqual(samples.count, 1)
            if camera == .hole {
                let sample = try XCTUnwrap(samples.first)
                let destination = try XCTUnwrap(context.sceneManifest.cameraPresets.first { $0.id == resolved.holeCameraPresetID })
                let red = try XCTUnwrap(native.first { $0.flagColor == .red })
                let redPose = try XCTUnwrap(context.sceneManifest.cameraPresets.first { $0.id == red.holeCameraPresetID })
                XCTAssertEqual(sample.positionRealityKit, RangeRealityCoordinateAdapter.realityKitPosition(from: destination.positionMeters))
                XCTAssertEqual(sample.lookAtRealityKit, RangeRealityCoordinateAdapter.realityKitPosition(from: destination.lookAtMeters))
                XCTAssertEqual(sample.verticalFOVDegrees, destination.fieldOfViewDegrees)
                XCTAssertNotEqual(destination.positionMeters, redPose.positionMeters)
            }
        }
    }
}
