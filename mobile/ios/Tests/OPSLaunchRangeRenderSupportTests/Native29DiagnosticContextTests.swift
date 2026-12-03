import XCTest
import CryptoKit
@testable import OPSLaunchRangeRenderSupport
@testable import OPSLaunchCore

final class Native29DiagnosticContextTests: XCTestCase {
    private func completePendingRow(id: String = "pending",
                                    candidateOnly: Bool = false,
                                    withEvidence: Bool = true) -> RangeBakedTurfSparseLODResource {
        let meshHash = String(repeating: "b", count: 64)
        let attributesHash = String(repeating: "c", count: 64)
        return RangeBakedTurfSparseLODResource(
            resourceID: id,
            prototypeID: "prototype",
            tier: "performance",
            chunkCell: "cell",
            triangleCount: 1,
            vertexCount: 3,
            boundsRK: [0, 0, 0, 1, 1, 1],
            uvNames: ["UV1"],
            heightToneUV1: true,
            retentionFraction: 1,
            sourceSHA256: meshHash,
            estimatedReadBytes: 1,
            runtimeLoadable: true,
            candidateOnly: candidateOnly,
            attributesComplete: true,
            appearanceConformanceAdmitted: false,
            runtimeModelSHA256: String(repeating: "a", count: 64),
            sourceMeshbinSHA256: meshHash,
            sourceAttributesSHA256: attributesHash,
            sourceAttributeSidecar: "evidence/attributes.bin",
            sourceInstanceIDAttribute: "sourceInstanceID",
            normalBaked: true,
            runtimeRootNormalMix: "source-corner-plus-default-up-v1",
            posePreserved: true,
            posePreservedFrom: "blender-source",
            sourceEdgeEvidence: withEvidence ? RangeBakedTurfSparseEdgeEvidence(
                id: "pass29-edge-grass-default-up-v1",
                sourceMeshbinSHA256: meshHash,
                sourceAttributesSHA256: attributesHash,
                sourceAttributeSidecar: "evidence/attributes.bin",
                sourceClumpIDAttribute: "clumpID",
                sourceBaseCenterAttribute: "baseCenter",
                sourceBladeShiftAttribute: "bladeShift",
                heightAttribute: "height",
                toneAttribute: "tone",
                normalPolicy: "source-corner-normal-plus-default-up-root-v1",
                outputSpace: "realityKitYUp",
                posePreservedFrom: "blender-source"
            ) : nil
        )
    }

    private func permitCopy(_ permit: Native29DiagnosticPermit,
                            runtimeResourceIDs: [String]) -> Native29DiagnosticPermit {
        Native29DiagnosticPermit(
            schema: permit.schema,
            diagnosticOnly: permit.diagnosticOnly,
            productionAdmission: permit.productionAdmission,
            pendingApprovalCount: permit.pendingApprovalCount,
            pendingSparseRowIDs: permit.pendingSparseRowIDs,
            sourceMasterSHA256: permit.sourceMasterSHA256,
            approvedCSHA256: permit.approvedCSHA256,
            defaultManifestSHA256: permit.defaultManifestSHA256,
            physicsSHA256: permit.physicsSHA256,
            pointIndexBindingsBound: permit.pointIndexBindingsBound,
            optionalV48Promoted: permit.optionalV48Promoted,
            appAdmissionBypass: permit.appAdmissionBypass,
            runtimeResourceIDs: runtimeResourceIDs,
            sparseAttributeEvidenceRuntimeReadRequired: permit.sparseAttributeEvidenceRuntimeReadRequired
        )
    }

    func testDiagnosticPresentationModeIsSeparateFromProduction() {
        XCTAssertFalse(Native29RangePresentationMode.production.isDiagnosticValidation)
        XCTAssertTrue(Native29RangePresentationMode.diagnosticValidation.isDiagnosticValidation)
        XCTAssertNotEqual(Native29RangePresentationMode.production,
                          Native29RangePresentationMode.diagnosticValidation)
    }

    func testMainRangeEntryPolicyRequiresExplicitDeveloperOS26GateAndAssets() {
        let needsDeveloperMode = Native29RangeEntryPolicy.resolve(
            developerMode: false,
            osMajorVersion: 26,
            diagnosticAssetsAvailable: true)
        XCTAssertEqual(needsDeveloperMode.availability, .requiresDeveloperMode)
        XCTAssertTrue(needsDeveloperMode.showsDiagnosticChoice)
        XCTAssertFalse(needsDeveloperMode.canOpenDiagnostic)

        let unsupportedOS = Native29RangeEntryPolicy.resolve(
            developerMode: true,
            osMajorVersion: 17,
            diagnosticAssetsAvailable: true)
        XCTAssertEqual(unsupportedOS.availability, .unsupportedOS)
        XCTAssertFalse(unsupportedOS.canOpenDiagnostic)

        let available = Native29RangeEntryPolicy.resolve(
            developerMode: true,
            osMajorVersion: 26,
            diagnosticAssetsAvailable: true)
        XCTAssertEqual(available.availability, .available)
        XCTAssertTrue(available.diagnosticAssetsAvailable)
        XCTAssertTrue(available.canOpenDiagnostic)
        XCTAssertTrue(available.statusMessage.contains("available"))
        XCTAssertFalse(available.statusMessage.localizedCaseInsensitiveContains("ready"))

        let missingAssets = Native29RangeEntryPolicy.resolve(
            developerMode: true,
            osMajorVersion: 26,
            diagnosticAssetsAvailable: false)
        XCTAssertEqual(missingAssets.availability, .assetsUnavailable)
        XCTAssertFalse(missingAssets.diagnosticAssetsAvailable)
        XCTAssertFalse(missingAssets.canOpenDiagnostic)

        let releaseBuild = Native29RangeEntryPolicy.resolve(
            developerMode: true,
            osMajorVersion: 26,
            diagnosticAssetsAvailable: true,
            isDebugBuild: false)
        XCTAssertEqual(releaseBuild.availability, .available)
        XCTAssertTrue(releaseBuild.canOpenDiagnostic)
    }

    func testRangeSceneSessionGuardRejectsStaleAndSameModeRequests() {
        var guardState = Native29RangeSceneSessionGuard()
        guardState.begin(modalGeneration: 4, sceneGeneration: 7, mode: .production)

        XCTAssertTrue(guardState.accepts(modalGeneration: 4, sceneGeneration: 7))
        XCTAssertFalse(guardState.request(mode: .production,
                                          modalGeneration: 4,
                                          sceneGeneration: 7))
        XCTAssertEqual(guardState.sceneGeneration, 7)

        XCTAssertFalse(guardState.request(mode: .diagnosticValidation,
                                          modalGeneration: 4,
                                          sceneGeneration: 6))
        XCTAssertTrue(guardState.request(mode: .diagnosticValidation,
                                         modalGeneration: 4,
                                         sceneGeneration: 7))
        XCTAssertEqual(guardState.sceneGeneration, 8)
        XCTAssertEqual(guardState.mode, .diagnosticValidation)

        // The old root cannot switch the new root back to Standard Range.
        XCTAssertFalse(guardState.request(mode: .production,
                                          modalGeneration: 4,
                                          sceneGeneration: 7))
        XCTAssertTrue(guardState.request(mode: .production,
                                         modalGeneration: 4,
                                         sceneGeneration: 8))
        XCTAssertEqual(guardState.sceneGeneration, 9)
        XCTAssertEqual(guardState.mode, .production)

        guardState.invalidate()
        XCTAssertFalse(guardState.accepts(modalGeneration: 4, sceneGeneration: 9))
    }

    func testPresentationAdmissionReconcilesInitialDenialActiveRevocationAndStandard() {
        let unavailable = Native29RangeEntryPolicy.resolve(
            developerMode: false,
            osMajorVersion: 26,
            diagnosticAssetsAvailable: false)

        XCTAssertEqual(
            Native29RangePresentationAdmission.reconcile(
                isPresented: true,
                requestedMode: .diagnosticValidation,
                activeMode: nil,
                policy: unavailable),
            .resetDiagnosticIntent)
        XCTAssertEqual(
            Native29RangePresentationAdmission.reconcile(
                isPresented: true,
                requestedMode: .production,
                activeMode: .diagnosticValidation,
                policy: unavailable),
            .dismissActiveDiagnostic)
        XCTAssertEqual(
            Native29RangePresentationAdmission.reconcile(
                isPresented: true,
                requestedMode: .production,
                activeMode: .production,
                policy: unavailable),
            .allow)

        let available = Native29RangeEntryPolicy.resolve(
            developerMode: true,
            osMajorVersion: 26,
            diagnosticAssetsAvailable: true)
        XCTAssertEqual(
            Native29RangePresentationAdmission.reconcile(
                isPresented: true,
                requestedMode: .diagnosticValidation,
                activeMode: .production,
                policy: available),
            .allow)
        // A caller which has already withdrawn the binding is allowed to
        // finish its ordinary dismissal path even if the live policy changed.
        XCTAssertEqual(
            Native29RangePresentationAdmission.reconcile(
                isPresented: false,
                requestedMode: .diagnosticValidation,
                activeMode: .diagnosticValidation,
                policy: unavailable),
            .allow)
    }

    func testPendingIDsAreDerivedAndProductionStillRejects() {
        let scene = RangeSceneManifest.privateCourseDrivingRange
        let context = Native29RangeSourceContext.fixture(scene: scene)
        let permit = Native29DiagnosticPermit(pendingSparseRowIDs: (0..<32).map { "pending-\($0)" })
        XCTAssertEqual(Native29DiagnosticPermit.pendingSparseRowIDs(in: context.visualManifest), [])
        XCTAssertThrowsError(try permit.validate(manifest: context.visualManifest,
                                                  actualManifestSHA256: Native29RangeSourceContext.visualManifestSHA256,
                                                  actualPhysicsSHA256: Native29RangeSourceContext.physicsSHA256))
        XCTAssertFalse(context.visualManifest.resources.contains { resource in
            resource.turfSpatial?.admits(.production) == true
        })
    }

    func testDiagnosticPermitCannotAcceptWrongIdentityOrApprovalState() {
        let permit = Native29DiagnosticPermit(pendingSparseRowIDs: (0..<32).map { "pending-\($0)" },
                                               defaultManifestSHA256: String(repeating: "0", count: 64))
        let manifest = Native29RangeSourceContext.fixture(scene: .privateCourseDrivingRange).visualManifest
        XCTAssertThrowsError(try permit.validate(manifest: manifest,
                                                  actualManifestSHA256: Native29RangeSourceContext.visualManifestSHA256,
                                                  actualPhysicsSHA256: Native29RangeSourceContext.physicsSHA256)) { error in
            guard case Native29DiagnosticContextError.invalidPermit = error else {
                return XCTFail("wrong error: \(error)")
            }
        }
    }

    func testDiagnosticPermitRelaxesOnlyExplicitPendingRow() {
        let pending = completePendingRow()
        let permit = Native29DiagnosticPermit(pendingSparseRowIDs: ["pending"] + (0..<31).map { "other-\($0)" })
        XCTAssertTrue(permit.admits(row: pending))
        let unknown = completePendingRow(id: "unknown")
        XCTAssertFalse(permit.admits(row: unknown))
        XCTAssertFalse(permit.admits(row: completePendingRow(id: "pending", withEvidence: false)))
        XCTAssertFalse(permit.admits(row: completePendingRow(id: "pending", candidateOnly: true)))
    }

    func testSafeResourceURLAllowsTrustedAncestorAliasButRejectsBoundaryLinksAndUnsafePaths() throws {
        guard let scratchPath = ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_SCRATCH"] else {
            throw XCTSkip("NATIVE29_DIAGNOSTIC_SCRATCH not supplied")
        }
        let fileManager = FileManager.default
        let scratch = URL(fileURLWithPath: scratchPath, isDirectory: true)
            .appendingPathComponent("safe-resource-url-\(UUID().uuidString)", isDirectory: true)
        let package = scratch.appendingPathComponent("target/package", isDirectory: true)
        let outside = scratch.appendingPathComponent("outside", isDirectory: true)
        let aliasParent = scratch.appendingPathComponent("ancestor-alias", isDirectory: true)
        let packageRootLink = scratch.appendingPathComponent("package-root-link", isDirectory: true)
        let internalLink = package.appendingPathComponent("internal-link", isDirectory: true)
        try fileManager.createDirectory(at: package.appendingPathComponent("fixed", isDirectory: true),
                                         withIntermediateDirectories: true)
        try fileManager.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data([0x01]).write(to: package.appendingPathComponent("fixed/resource.bin"))
        try Data([0x02]).write(to: outside.appendingPathComponent("escape.bin"))
        defer { try? fileManager.removeItem(at: scratch) }

        try fileManager.createSymbolicLink(at: aliasParent,
                                           withDestinationURL: package.deletingLastPathComponent())
        let aliasedRoot = aliasParent.appendingPathComponent("package", isDirectory: true)
        let aliasedResource = try Native29DiagnosticContext.safeResourceURL(
            rootURL: aliasedRoot,
            path: "fixed/resource.bin")
        XCTAssertTrue(aliasedResource.path.hasSuffix("/ancestor-alias/package/fixed/resource.bin"))

        try fileManager.createSymbolicLink(at: packageRootLink, withDestinationURL: package)
        XCTAssertThrowsError(try Native29DiagnosticContext.safeResourceURL(
            rootURL: packageRootLink,
            path: "fixed/resource.bin")) { error in
            XCTAssertEqual(error as? Native29DiagnosticContextError,
                           .unsafeRuntimePath("fixed/resource.bin"))
        }

        try fileManager.createSymbolicLink(at: internalLink, withDestinationURL: outside)
        XCTAssertThrowsError(try Native29DiagnosticContext.safeResourceURL(
            rootURL: package,
            path: "internal-link/escape.bin")) { error in
            XCTAssertEqual(error as? Native29DiagnosticContextError,
                           .unsafeRuntimePath("internal-link/escape.bin"))
        }

        // The final path component is part of the package trust boundary too.
        // Exercise both a link out of the package and a link to another
        // package file; a final-component-only check must reject both before
        // canonical containment or byte verification can run.
        let leafOutsideLink = package.appendingPathComponent("fixed/leaf-outside.bin")
        try fileManager.createSymbolicLink(at: leafOutsideLink,
                                           withDestinationURL: outside.appendingPathComponent("escape.bin"))
        XCTAssertThrowsError(try Native29DiagnosticContext.safeResourceURL(
            rootURL: package,
            path: "fixed/leaf-outside.bin")) { error in
            XCTAssertEqual(error as? Native29DiagnosticContextError,
                           .unsafeRuntimePath("fixed/leaf-outside.bin"))
        }

        let leafInsideLink = package.appendingPathComponent("fixed/leaf-inside.bin")
        try fileManager.createSymbolicLink(at: leafInsideLink,
                                           withDestinationURL: package.appendingPathComponent("fixed/resource.bin"))
        XCTAssertThrowsError(try Native29DiagnosticContext.safeResourceURL(
            rootURL: package,
            path: "fixed/leaf-inside.bin")) { error in
            XCTAssertEqual(error as? Native29DiagnosticContextError,
                           .unsafeRuntimePath("fixed/leaf-inside.bin"))
        }

        for unsafePath in ["/etc/passwd", "../escape.bin", "fixed/../../escape.bin", "scheme://resource"] {
            XCTAssertThrowsError(try Native29DiagnosticContext.safeResourceURL(
                rootURL: package,
                path: unsafePath)) { error in
                XCTAssertEqual(error as? Native29DiagnosticContextError,
                               .unsafeRuntimePath(unsafePath))
            }
        }
    }

    func testRuntimeFileValidationRejectsMissingAndTamperedResourceAndStreamBytes() throws {
        guard let scratchPath = ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_SCRATCH"] else {
            throw XCTSkip("NATIVE29_DIAGNOSTIC_SCRATCH not supplied")
        }
        let fileManager = FileManager.default
        let scratch = URL(fileURLWithPath: scratchPath, isDirectory: true)
            .appendingPathComponent("runtime-file-validation-(UUID().uuidString)", isDirectory: true)
        let package = scratch.appendingPathComponent("package", isDirectory: true)
        let resourceURL = package.appendingPathComponent("fixed/resource.bin")
        let streamURL = package.appendingPathComponent("fixed/stream.bin")
        try fileManager.createDirectory(at: resourceURL.deletingLastPathComponent(),
                                         withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: scratch) }

        let original = Data([0x01, 0x02, 0x03])
        let expected = SHA256.hash(data: original).map { String(format: "%02x", $0) }.joined()
        try original.write(to: resourceURL)
        try original.write(to: streamURL)

        let resourcePath = try Native29DiagnosticContext.safeResourceURL(
            rootURL: package,
            path: "fixed/resource.bin")
        XCTAssertNoThrow(try Native29DiagnosticContext.verifyFile(
            resourcePath,
            id: "resource",
            expected: expected))
        let streamPath = try Native29DiagnosticContext.safeResourceURL(
            rootURL: package,
            path: "fixed/stream.bin")
        XCTAssertNoThrow(try Native29DiagnosticContext.verifyFile(
            streamPath,
            id: "stream",
            expected: expected,
            stream: true))

        let missingPath = try Native29DiagnosticContext.safeResourceURL(
            rootURL: package,
            path: "fixed/missing.bin")
        XCTAssertThrowsError(try Native29DiagnosticContext.verifyFile(
            missingPath,
            id: "missing",
            expected: expected)) { error in
            XCTAssertEqual(error as? Native29DiagnosticContextError,
                           .missingRuntimeResource("missing"))
        }

        try Data([0x09, 0x08, 0x07]).write(to: resourceURL)
        XCTAssertThrowsError(try Native29DiagnosticContext.verifyFile(
            resourcePath,
            id: "resource",
            expected: expected)) { error in
            guard case .runtimeResourceHashMismatch(let id, let expectedHash, _) = error as? Native29DiagnosticContextError else {
                return XCTFail("unexpected resource error: (error)")
            }
            XCTAssertEqual(id, "resource")
            XCTAssertEqual(expectedHash, expected)
        }

        try Data([0x06, 0x05, 0x04]).write(to: streamURL)
        XCTAssertThrowsError(try Native29DiagnosticContext.verifyFile(
            streamPath,
            id: "stream",
            expected: expected,
            stream: true)) { error in
            guard case .runtimeStreamHashMismatch(let id, let expectedHash, _) = error as? Native29DiagnosticContextError else {
                return XCTFail("unexpected stream error: (error)")
            }
            XCTAssertEqual(id, "stream")
            XCTAssertEqual(expectedHash, expected)
        }
    }

    func testExternalDiagnosticBundleLoadsThroughTrustedAncestorAlias() throws {
        guard let packagePath = ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_PACKAGE"] else {
            if ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_REQUIRE"] == "1" {
                XCTFail("NATIVE29_DIAGNOSTIC_PACKAGE is required for the external alias closure check")
            }
            return
        }
        guard let scratchPath = ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_SCRATCH"] else {
            if ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_REQUIRE"] == "1" {
                XCTFail("NATIVE29_DIAGNOSTIC_SCRATCH is required for the external alias closure check")
            }
            return
        }
        let fileManager = FileManager.default
        let package = URL(fileURLWithPath: packagePath, isDirectory: true)
        let scratch = URL(fileURLWithPath: scratchPath, isDirectory: true)
            .appendingPathComponent("external-ancestor-alias-\(UUID().uuidString)", isDirectory: true)
        let aliasParent = scratch.appendingPathComponent("Native29Diagnostic", isDirectory: true)
        try fileManager.createDirectory(at: scratch, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: aliasParent,
                                           withDestinationURL: package.deletingLastPathComponent())
        defer { try? fileManager.removeItem(at: scratch) }

        let aliasedPackage = aliasParent.appendingPathComponent(package.lastPathComponent,
                                                                 isDirectory: true)
        let context = try Native29DiagnosticContext.load(rootURL: aliasedPackage)
        XCTAssertEqual(context.permit.runtimeResourceIDs.count, 918)
        XCTAssertEqual(context.runtimeResourceCount, 827)
        XCTAssertEqual(context.permit.productionAdmission, "BLOCKED")
    }

    func testExternalDiagnosticBundleWhenSupplied() throws {
        guard let packagePath = ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_PACKAGE"] else {
            if ProcessInfo.processInfo.environment["NATIVE29_DIAGNOSTIC_REQUIRE"] == "1" {
                XCTFail("NATIVE29_DIAGNOSTIC_PACKAGE is required for the external closure check")
            }
            return
        }
        let context = try Native29DiagnosticContext.load(rootURL: URL(fileURLWithPath: packagePath,
                                                                        isDirectory: true))
        XCTAssertEqual(context.permit.pendingApprovalCount, 33)
        XCTAssertEqual(context.permit.pendingSparseRowIDs.count, 32)
        XCTAssertEqual(context.permit.runtimeResourceIDs.count, 918)
        XCTAssertEqual(Native29DiagnosticPermit.runtimeClosureDigest(context.permit.runtimeResourceIDs),
                       Native29DiagnosticPermit.expectedRuntimeClosureSHA256)
        let omittedPermit = permitCopy(context.permit,
                                       runtimeResourceIDs: Array(context.permit.runtimeResourceIDs.dropLast()))
        XCTAssertThrowsError(try omittedPermit.validate(
            manifest: context.source.visualManifest,
            actualManifestSHA256: context.source.visualManifestSHA256,
            actualPhysicsSHA256: context.source.physicsSHA256
        ))
        let addedPermit = permitCopy(context.permit,
                                     runtimeResourceIDs: context.permit.runtimeResourceIDs + ["unselected-resource"])
        XCTAssertThrowsError(try addedPermit.validate(
            manifest: context.source.visualManifest,
            actualManifestSHA256: context.source.visualManifestSHA256,
            actualPhysicsSHA256: context.source.physicsSHA256
        ))
        let duplicateIDs = Array(context.permit.runtimeResourceIDs.dropLast()) +
            [context.permit.runtimeResourceIDs[0]]
        XCTAssertEqual(duplicateIDs.count, context.permit.runtimeResourceIDs.count)
        let duplicatePermit = permitCopy(context.permit, runtimeResourceIDs: duplicateIDs)
        XCTAssertThrowsError(try duplicatePermit.validate(
            manifest: context.source.visualManifest,
            actualManifestSHA256: context.source.visualManifestSHA256,
            actualPhysicsSHA256: context.source.physicsSHA256
        ))
        // The context reports the logical selected-resource workload (shared
        // physical paths count once per manifest resource) and the physical
        // path count used by the staged package separately.
        XCTAssertEqual(context.runtimeResourceCount, 827)
        XCTAssertEqual(context.runtimeResourceBytes, 4_219_464_786)
        XCTAssertEqual(context.identity.visualManifestSHA256,
                       Native29RangeSourceContext.visualManifestSHA256)
        XCTAssertEqual(context.identity.physicsSHA256,
                       Native29RangeSourceContext.physicsSHA256)
        XCTAssertEqual(context.identity.geometrySourceSHA256,
                       Native29RangeSourceContext.geometrySourceSHA256)
        XCTAssertEqual(context.identity.cameraSourceSHA256,
                       Native29RangeSourceContext.cameraSourceSHA256)
        XCTAssertEqual(context.identity.physicsSceneID, "ops-private-range-pass29-native29")
        XCTAssertEqual(context.source.sceneManifest.coordinateSystem, .targetLineSI)
        XCTAssertEqual(context.source.sceneManifest.physicsMode, .heightAwareV2)
        let anchor = context.source.sceneManifest.launchAnchor
        XCTAssertEqual(anchor.groundPositionMeters.x, -8.600000381469727, accuracy: 1e-9)
        XCTAssertEqual(anchor.groundPositionMeters.y, 0, accuracy: 1e-12)
        XCTAssertEqual(anchor.groundPositionMeters.z, 0.052435532212257385, accuracy: 1e-9)
        XCTAssertEqual(anchor.sourceLaunchSeatMeters?.x ?? .nan, -8.600000381469727, accuracy: 1e-9)
        XCTAssertEqual(anchor.sourceLaunchSeatMeters?.z ?? .nan, 0.052435532212257385, accuracy: 1e-9)
        XCTAssertEqual(anchor.ballCenterMeters.z, 0.07378552854061127, accuracy: 1e-9)
        XCTAssertEqual(anchor.ballRadiusMeters, 0.021349996328353882, accuracy: 1e-9)
        XCTAssertEqual(anchor.sourceObjectIDs, ["Shot_Teed_Ball"])
        XCTAssertEqual(anchor.bayIndex, 6)
        // The diagnostic permit can expose the source-complete package for
        // evidence collection, but it must never turn on the production
        // Native29 admission bit or make the normal presentation mode
        // diagnostic by implication.
        XCTAssertTrue(context.permit.diagnosticOnly)
        XCTAssertEqual(context.permit.productionAdmission, "BLOCKED")
        XCTAssertFalse(Native29RangePresentationMode.production.isDiagnosticValidation)
        XCTAssertFalse(context.source.visualManifest.wholeCandidateReconciliationV28?.isProductionRuntimeAdmitted == true)
        XCTAssertTrue(context.source.visualManifest.resources.contains { resource in
            resource.turfSpatial?.isFinalRuntimeLoadable == false
        })
    }
}
