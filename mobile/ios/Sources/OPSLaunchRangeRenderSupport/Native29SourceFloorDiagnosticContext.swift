// SPDX-License-Identifier: AGPL-3.0-or-later
import Foundation
#if DEBUG
import CryptoKit
import OPSLaunchCore

/// A single reviewed proposal revision, never a registry selected by a file.
/// This context is not wired into ordinary Range or a phone launch route.
/// The original Native29DiagnosticPermit validator retains its sealed pair.
public struct Native29SourceFloorDiagnosticContext: @unchecked Sendable {
    public static let manifestSHA256 = "354e46e8838f4af8fa5ad726ab8ea0e5a5b1e9a583b8199d8a10da3cbb46b5fe"
    public static let contractSHA256 = "48ddbdad3e18cabbd23a7c8a8cc7b8c83c87eddfca17b58bde4a20c19245a9ef"
    public static let contractByteCount = 65_035
    public static let runtimeClosureSHA256 = "78cc4924389b9152d65dfea7967dc5bb3fd0c5514b5c382310bd3a463a281115"
    public static let pendingRowsSHA256 = "e395eaba41dc9c004ebdfbeb43f8f39ff8cc3d8adcb9c613eae9addc68109edc"
    public static let producerClosureSHA256 = "735aa31076e650b84d3b5cd84a025db5ebfe0f33759244c7416a3e81d8695953"
    public static let producerPairDocumentSHA256 = "aa42811edd1f82be62d2e8ee44295b56d4bee4f96562cf63be1231eeea8d430b"
    public static let pairIdentitySHA256 = "bd3c3399019e1fcc9f2a634f38166a2f57563d91e70f5116305fa6721827165b"
    // These exact canonical bindings were independently resolved against the
    // original source nodes/owner joins. JSON cannot add a revision here.
    private static let canonicalBindings = [
        "mat-wood-baystand-0139-source-image-grade-r1": "5793742f7ad013817911ce2b78b9a2b5433fe6c6775830d1b478082e0148fd4e",
        "mat-pass22-opening-trim-0078-source-image-grade-r1": "bfca93e0098129be127b431aafbc3b92e6bf207f15960c577ab27b9aa58ddc84",
        "mat-pass22-opening-timber-0077-source-image-grade-r1": "df772fb1a9b11a898cddb1c38a8e72d26fa28df836409272a3c20e560e19fa79"
    ]
    /// Constructed only after all exact pair/source/closure checks. This
    /// fixture plan is not a general-purpose material admission capability.
    public typealias FixtureModel = Native29Static17DiagnosticContext.FixtureModel
    public static let ballModelID = "model-ball92-pb-r1-c46aff5b06fa3a35"
    public static let ballMaterialID = "mat-ball92-source-normal-r1"
    public static let sourceObservationSHA256 = "9e9231efcad8f732cb1fbf525af5981f80b66b7b51b286c4b934f70c4e1fed5b"
    public static let sourceJoinSHA256 = "1e393dd77e99a7d894893af6eaf3d224e35f4385fe63546f9330c63ce55198cc"
    public let sourceFloorAuthority: RangeSourceFloorDiagnosticAuthority
    public let cameraComposedFloorAuthority: RangeSourceFloorDiagnosticAuthority
    public let floorFamily: RangeResolvedSourceFloorFamily
    public let porchAuthority: RangePorchDiagnosticAuthority
    public let cameraComposedPorchAuthority: RangePorchDiagnosticAuthority
    public let porchCohort: RangeResolvedPorchCohort
    public let sourceRampWeightAuthority: RangeSourceRampWeightAuthority
    public let cameraComposedRampAuthority: RangeSourceRampWeightAuthority
    public let rampCohort: RangeResolvedSourceRampWeightCohort
    public let sourceFourImagePBRAuthority: RangeSourceFourImagePBRAuthority
    public let cameraComposedFourImageAuthority: RangeSourceFourImagePBRAuthority
    public let bunkerFixtureModels: [String: FixtureModel]
    public let sourceBunkerAuthority: RangeSourceBunkerAuthority
    public let cameraComposedBunkerAuthority: RangeSourceBunkerAuthority
    public let mulchFixtureModels: [String: FixtureModel]
    public let mulchLinearDiagnosticAuthority: RangeMulchLinearDiagnosticAuthority
    public let cameraComposedMulchAuthority: RangeMulchLinearDiagnosticAuthority
    public let chairFixtureModels: [String: FixtureModel]
    public let planterFixtureModels: [String: FixtureModel]
    public let ballFixtureModel: FixtureModel
    public let sourceNormalMapAuthority: RangeSourceNormalMapAuthority
    public let cameraComposedNormalAuthority: RangeSourceNormalMapAuthority
    public let staticFixtureModels: [String: FixtureModel]
    public let sourceImageGradeAuthority: RangeSourceImageGradeAuthority
    public let cameraComposedAssets: RangeBakedAssetManifest
    public let cameraComposedAuthority: RangeSourceImageGradeAuthority
    public let source: Native29RangeSourceContext
    public let permit: Native29DiagnosticPermit
    public let runtimeResourceCount: Int
    public let runtimeResourceBytes: Int64
    public let diagnosticContractSHA256: String

    private init(source: Native29RangeSourceContext, permit: Native29DiagnosticPermit,
                 runtimeResourceCount: Int, runtimeResourceBytes: Int64, floorModels: [RangeSourceFloorModelBinding]) throws {
        self.sourceFloorAuthority = try Self.floorAuthority(for: source.visualManifest, representation: "raw", permit: permit, models: floorModels)
        self.floorFamily = try sourceFloorAuthority.prepare(manifest: source.visualManifest)
        self.porchAuthority = try Self.porchAuthority(for: source.visualManifest, representation: "raw", permit: permit)
        self.porchCohort = try porchAuthority.prepare(manifest: source.visualManifest)
        self.sourceRampWeightAuthority = try Self.rampAuthority(for: source.visualManifest, representation: "raw", permit: permit)
        self.rampCohort = try sourceRampWeightAuthority.prepare(manifest: source.visualManifest)
        _ = try source.visualManifest.validated(sourceRampWeightAuthority: sourceRampWeightAuthority, sourceFloorAuthority: sourceFloorAuthority)
        self.bunkerFixtureModels = try Self.bunkerModels(in: source.visualManifest)
        self.sourceBunkerAuthority = try Self.bunkerAuthority(for: source.visualManifest, representation: "raw")
        self.mulchFixtureModels = try Self.mulchModels(in: source.visualManifest)
        self.mulchLinearDiagnosticAuthority = try Self.mulchAuthority(for: source.visualManifest, representation: "raw")
        self.chairFixtureModels = try Self.chairModels(in: source.visualManifest)
        self.planterFixtureModels = try Self.planterModels(in: source.visualManifest)
        self.sourceFourImagePBRAuthority = try Self.fourImageAuthority(for: source.visualManifest, representation: "raw")
        self.staticFixtureModels = try Self.fixtureModels(in: source.visualManifest)
        self.ballFixtureModel = try Self.ballFixture(in: source.visualManifest)
        self.sourceNormalMapAuthority = try Self.normalAuthority(for: source.visualManifest, representation: "raw")
        self.sourceImageGradeAuthority = try Self.authority(for: source.visualManifest, representation: "raw")
        let composed = RangeNativeCameraComposition.applying(native: source.sceneManifest, to: source.visualManifest)
        self.cameraComposedFloorAuthority = try Self.floorAuthority(for: composed, representation: "native-camera-composed", permit: permit, models: floorModels)
        self.cameraComposedRampAuthority = try Self.rampAuthority(for: composed, representation: "native-camera-composed", permit: permit)
        self.cameraComposedPorchAuthority = try Self.porchAuthority(for: composed, representation: "native-camera-composed", permit: permit)
        _ = try cameraComposedPorchAuthority.prepare(manifest: composed)
        self.cameraComposedAssets = try composed.validated(sourceRampWeightAuthority: cameraComposedRampAuthority, sourceFloorAuthority: cameraComposedFloorAuthority)
        self.cameraComposedBunkerAuthority = try Self.bunkerAuthority(for: cameraComposedAssets, representation: "native-camera-composed")
        self.cameraComposedMulchAuthority = try Self.mulchAuthority(for: cameraComposedAssets, representation: "native-camera-composed")
        self.cameraComposedAuthority = try Self.authority(for: cameraComposedAssets, representation: "native-camera-composed")
        self.cameraComposedFourImageAuthority = try Self.fourImageAuthority(for: cameraComposedAssets, representation: "native-camera-composed")
        self.cameraComposedNormalAuthority = try Self.normalAuthority(for: cameraComposedAssets, representation: "native-camera-composed")
        self.source = source
        self.permit = permit
        self.runtimeResourceCount = runtimeResourceCount
        self.runtimeResourceBytes = runtimeResourceBytes
        self.diagnosticContractSHA256 = Self.contractSHA256
    }

    /// Authenticate the exact buffer handed to the decoder. The earlier
    /// package-sidecar pass cannot authenticate a later replacement read.
    static func decodePinnedFloorModels(_ data: Data) throws -> [RangeSourceFloorModelBinding] {
        guard data.count == 20_259,
              RangeCanonicalWire.sha256Hex(data) == "6579591dc7a68cd084952ea4357f43757da427553c53e07ace21a37bae1879cb" else {
            throw Native29DiagnosticContextError.identityMismatch("source_floor_models.json")
        }
        return try JSONDecoder().decode([RangeSourceFloorModelBinding].self, from: data)
    }

    public static func load(rootURL: URL) throws -> Self {
        // This preflight hashes scalar payloads too: reject unsupported actual
        // platforms before even probing the package path. No caller OS override.
        try RangeSourceRampWeightContract.requirePlatform()
        guard rootURL.isFileURL else { throw Native29RangeSourceContextError.missingRoot }
        try Task.checkCancellation()
        // Apply the same link/containment boundary before any input read.
        _ = try Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: "mobile_manifest.json")
        _ = try Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: "physics/range_scene_native29.json")
        let contractURL = try Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: "diagnostic_contract.json")
        let data = try Data(contentsOf: contractURL, options: [.mappedIfSafe])
        let permit = try decodePinnedPermit(data)
        for (path, size, digest) in [
            ("source_floor_models.json", 20259, "6579591dc7a68cd084952ea4357f43757da427553c53e07ace21a37bae1879cb"),
            ("source_floor_receiver_policy.json", 488138, "cd3e68dfec8efaf1fc8cf0c38ae05bd26c62f36af99eb7f10a3fc406532595c9"),
            ("source_floor_source_materials.json", 28999, "733ee3effb64bc11c04e5e5467dfbbe094790c73492ec6dca3e5e1e248f5bc6e"),
            ("source_floor_exact_delta.json", 108369, "3c4a6f2ab86a1dc66fcc18020eea98c84ff234b6dccee27d7e33f4fcf52f5a08"),
            ("source_floor_runtime_closure.json", 79655, "0861941056ee081d2d19b4088d1cf45ea2bc43efa2697a1562f59c62e43ba90f"),
            ("source_floor_metadata_correction.json", 3883, "58c8599034e0e446e2d63c0823ab18883c8a464116d28283e263d06e53f089e5"),
            ("porch_exact_delta.json", 17386, "623ff40096df8199f974814e119aed41240b60178f090666ad96de661e53ee65"),
            ("porch_import_observation.json", 18336, "d947b7887537acf815eaace90581bead532014e2ecd9f8daa70c163e1c2e7fe4"),
            ("porch_lineage.json", 1268451, "d035779f579215d3559537c72cd861f5f75acce7b98b218210fec66b917151cb"),
            ("porch_owner_join.json", 12144, "01afe480b1f70d1771f25a54e66ed8e2a71fcc24bf6aa953a40f21048c06985b"),
            ("porch_receiver_policy.json", 5830, "7bbd59d681263a3ec91639afc5436a016695d74761334b0a1c1748b7055800aa"),
            ("porch_runtime_closure.json", 127202, "07b07ba99df2d86a1d877970dd1c8b9779424a69eb5cedcc8aa570ddb082bda4"),
            ("porch_source_proposal.json", 35034, "fe320c4561ff16fe78bb9bbbab96118e59a1bce3584ceec79e767447adefc92a"),
            ("porch_stage_a_review.json", 4829, "45a0916e6074a6ab138c9ea6defa9120805e1f01f23b1c6d7848caddc1be77b9"),
            ("ceiling_proposed_context_lineage_r1.json", 4155, "dab224f50f353c04cb59f26e6974d290a2853eafe4c54137b580327879d38b0e"),
            ("ceiling_pointer_delta_r1.json", 35992, "8967a9f3cc517e876b0d35ffc1259d4fb97d1048cc37885802bb2f0aada192f0"),
            ("ceiling_material_closures_r1.json", 1179, "851debcd2b354ea1f01680274bfc2770184b2e6165d96ba9a0c7444ea908bdc5"),
            ("ceiling_runtime_closure_r1.json", 699908, "69b48db40347c28e7b1f601c0dfa31114180623bd73b80b380f967b1c0d88379"),
            ("ceiling_structural_vs_permitted_r2.json", 260000, "a688f7bf156d607ceacdafc1aedb60691e91f491f059f8324aff237939d5da51"),
            ("ceiling_preservation_r1.json", 1733, "ed682ae893eb30d82cce341a26195739b5f82c3eab628763f4f3822d7ad0f733"),

            ("bunker12_records.json", 45260, "5a4010a07f0edb8569538bc18e8a01b5bde33188b976256d7b77e47b1fb2fc25"),
            ("bunker12_exact_delta.json", 48331, "2bc28a495d7bfcee859e2b2e0b79207473402c05a858bcc4eb5b5d657452f1e5"),
            ("bunker12_lineage.json", 704619, "63c93f490fc8939dd28540c2127eefe0d981180cdde7418098b2e01834116c32"),
            ("bunker12_resource_closure.json", 67959, "735aa31076e650b84d3b5cd84a025db5ebfe0f33759244c7416a3e81d8695953"),
            ("bunker12_pair.json", 1281, "aa42811edd1f82be62d2e8ee44295b56d4bee4f96562cf63be1231eeea8d430b"),
            ("bunker12_source_maprange.json", 52850, "b4d32dd0e594ed4112bbddd3690db1c47350372184cdfd8c8bab2ff545c2fa3b"),
            ("bunker12_source_graph.json", 63571, "bb448e35caf6f4a3f470b0404f3412b470b3b57c1dada7ab273ca251bc6a0182"),
            ("bunker12_source_owner_join.json", 42126, "498e67ae0af1594ad127b6a1b7b6da94563bd436734abfab0ce1867498613feb"),
            ("bunker12_source_frames.json", 32599, "0fc118f60758ea0049cca4a3d7ebca24e3058b73ae1849975db381572d11613e"),
            ("bunker12_source_generated.json", 24132, "a76285106f02c3d020a1c6ca173b438fa1e0aa0214d0ea63ca7bcf7a7874c46d"),
            ("bunker12_source_maps.json", 3927, "af57372795d1258f9568627b51ed26e46f53464338678d3253e8ac8b99797b0f"),
            ("bunker12_source_selected.json", 64230, "004da61c23543c2a97f2fc016b611b8856aa3f34ede8e021ce6c8e1fa1385edc"),
            ("bunker12_source_coordinates.json", 6962, "effe76ab1c4ca839ef88b044b7dd4555f5c15253d6d7e5ac11953aff2f435b4a"),
            ("bunker12_ao_finite_review.json", 20534, "dc7c2e4b0062a966afa3fb4ed2f3ef46dedefcfba518a605c59eb48300ea61ce"),
            ("bunker12_frame_build.json", 31291, "ee6cd14b6427397a2b83394a3a6a24a5816a718c5d952cdc6d71c335f2873aec"),
            ("bunker12_operation_bits.json", 1283, "e46baa797aec9e1bfa659fd7530945a9ca3a6c51fb227e6ea054187e18c3dcf8"),
            ("bunker12_canonical.json", 12571, "1777b26fa7211039bf59412ce1f48e40f8026f067c8537b0751cd5fbc18a8186"),
            ("mulch6_producer_pair.json", 4241, "273c901841e472543033bcfadddeeb944cc94537c20bc45c8f076c9519337817"),
            ("mulch6_lineage.json", 835173, "adba133a4b6cbcbbfa1731f1d920e4c7a29d123de49b02b970960f985c668348"),
            ("mulch6_resource_closure.json", 913856, "8aa10522c9de8218a4505eefc249fbde5dfd6a681a8ddadcad55e8bc1c91a942"),
            ("mulch6_records.json", 51189, "22645d3c4c550497ea2ed06da3a74d4263e3f3a485e97e58c51df7b38fb79cfd"),
            ("mulch6_fixture_inputs.json", 13546, "0e9f49bfca0c777b55d49c211d78d19d1394597fc6c6653271f6a465ff7d1675"),
            ("mulch6_source_qualification.json", 47300, "bb2b4d250f8a29469e484ba03cef4a543b7f3607bb82d7e4f887bb7972469b75"),
            ("mulch6_exact_delta.json", 26476, "08e93219b52737afd5a9c0b352fd59be82d6672f29f0de99998461d95523cd0b"),
            ("mulch6_producer_verification.json", 2350, "841fb66fbc6dce90131eb806246f5f06a847e1dea2bf4cee26506312165bf657"),
            ("mulch6_source_observation.json", 13438, "40287048d85f35bddf2c30d494b9fd7fed06acde3b502791bcc16a1ff46f6123"),
            ("mulch6_real_proposal.json", 79261, "b509c9a942aecc1661b14dba413a016b637f3f71cd9d89ea4ed60289af657936"),
            ("mulch6_source_config.ocio", 68593, "df5714c85d5afb5e9762281503a0c48a9f65dadb22d32a3aee50c454a0821f62"),
            ("mulch6_color_api.json", 111231, "55d736529e80e0a9869a05d523f5565a2f351848fe41b51154ed14f65c1ea96c"),
            ("chair4_producer_pair.json", 4955, "e01dbc82ede1916f531a372175a620f10e9ee5c35a78069fa4648757f7ec5e20"),
            ("chair4_lineage.json", 832634, "332e79cc55826f23258bf841a3c81388c35ceffc15cc3e8bba8967194d7e7a20"),
            ("chair4_resource_closure.json", 932537, "6245408eaa39b4c3bb9d298dcd13e1e205487f749e6676ad932761957cc39e7c"),
            ("chair4_records.json", 48688, "415c48f09c612fee7be63fa5cfe2f3cdd80ad6d57e43bfab703d0e26fdaa6c24"),
            ("chair4_fixture_inputs.json", 12094, "98411d87f2ef6f94547a0c421707f41855ae1b0a295372cc02382f094436331a"),
            ("chair4_source_qualification.json", 49836, "4fdecdc92dd1c597452e9adf2faeb37322af0604e1aa74c80e309aee47c22655"),
            ("chair4_exact_delta.json", 42813, "35b7947248267a72524984e9ff019b8e06a8e36c301b1290a1d2ec4d247ab76d"),
            ("chair4_producer_verification.json", 2635, "59e8b623da7a3b2e87a3d119d732dbe5121738016042af3b7ce04758bc1a93e8"),
            ("planter5_producer_pair.json", 5481, "1d60366c38310d799ec9134aa12f1481fd067821f8bb26a59be2f5e3fe3a0532"),
            ("planter5_lineage.json", 829759, "aa51924acff0fd12366c40b4b22ee1d43f80a0e1b7edcf1715eb46c7e4e55122"),
            ("planter5_source_join.json", 62345, "6498d450d6238cbbabeebc66a663815676e84ac0ce9eab609ee919f52da1006b"),
            ("planter5_resource_closure.json", 727195, "a9abd07b726ee08777aa6ec37bc051525794500146d2bd76a31e9a45a5f38c1a"),
            ("planter5_records.json", 40900, "8e6660e63874fd72f80f4b89b07d5e08e14f90e0e2f8eb39cdf7e09da1cbb8b0"),
            ("planter5_fixture_inputs.json", 31455, "ab0b9c52d8ee91670c96cd54f4c8ff467c4a22a6fd9bf51156349101b865557a"),
            ("planter5_canonical.json", 19711, "9b3bc5abc80485d65176eefea26a4445dd7de2e5e0e753dfd47db56e77559941"),
            ("planter5_exact_delta.json", 35701, "c757813a69b8d0ccd11bb1e10d43756d34b88a93b3316c16ef02c28d5df6a094"),
            ("planter5_historical_union.json", 244380, "debdee9efd6d57ebc677413a11dade474f15f52ff3d76a12d77137e00c9775b2"),
            ("ball92_producer_pair.json", 6379, "b73fec6634602ea43e207623fb6ec83588aeba4b63aad225d6bd26d52409ca01"),
            ("ball92_producer_verification.json", 2130, "67401cb4487bfca45b84cdfe4d072f0ddfbb573f0d1511afaaed4f418a3e603d"),
            ("ball92_resource_closure.json", 6319, "41c36da5ce4144b7abe6e6bdc837fb70e92f5ef97eff8253c3e1b7ff7943ea67"),
            ("ball92_owner_source_join.json", 203310, "1e393dd77e99a7d894893af6eaf3d224e35f4385fe63546f9330c63ce55198cc"),
            ("ball92_fixture_inputs.json", 12259, "84d9580488bcbd8559b6b144e99d76792f860e83afc0912e290acfe4a58d0e2a"),
            ("ball92_records.json", 16056, "31fd5e1b43df8f7b4ebee9c104e0feb1c049e0cf185aaecf27b743bd4008f621"),
            ("ball92_source_observation.json", 26964, "9e9231efcad8f732cb1fbf525af5981f80b66b7b51b286c4b934f70c4e1fed5b"),
            ("ball92_source_scalar_oracle.json", 61506, "816d3a9ab44730d20c29eca580bfbe6f1769614a94f3a48f73dbe6eaed3dda26"),
            ("ball92_source_frame_fixture.json", 23744, "1eb9a1c51ed13ab403412c4d2fcc4007058e455726b1c8f9b67a1cfbed4234b7"),
            ("static17_producer_closure.json", 5361, "a485d2cceb998bd34dad4e2daabc1896ae0e9f808b5b58518f7602e9016d00a6"),
            ("static17_producer_pair.json", 5415, "bba22fe334d4d2f9bc40029ce5bb5d7f3d955e37f762e10018b9728a851ab6b3"),
            ("static17_resource_closure.json", 60294, "0278f6a71f001f6d45763815896e7f6e69700f8b27251cf0696757ac43a66746"),
            ("static17_slot_join.json", 31716, "69a77038ebdc22394bfcce12a513d599824cd61b20ba20517e21f44b40196337"),
            ("static17_binding_payload.json", 212344, "0c7dc477f789701b168fac685e1e7189411ad16a4d80b7707418e27a438933b0"),
            ("static17_fixture_inputs.json", 21497, "06af1297647381d179fbf0971094f9394c274bb1c9012ed36cf8b7ae37279c0f"),
            ("static17_source_batch.json", 129707, "2e652897490b955965421aecdafa8c9defb392e66f758349a68db5ce6c2bde10")] {
            let url = try Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: path)
            let bytes = try Data(contentsOf: url, options: [.mappedIfSafe])
            guard bytes.count == size, RangeCanonicalWire.sha256Hex(bytes) == digest else {
                throw Native29DiagnosticContextError.identityMismatch(path)
            }
        }
        let lineageData = try Data(contentsOf: Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: "bunker12_lineage.json"))
        guard let lineage = try JSONSerialization.jsonObject(with: lineageData) as? [String: Any],
              (lineage["parent"] as? [String: Any])?["sha256"] as? String == Native29Mulch6DiagnosticContext.manifestSHA256,
              (lineage["child"] as? [String: Any])?["sha256"] as? String == Native29Bunker12DiagnosticContext.manifestSHA256,
              (lineage["parentHistoricalAppContract"] as? [String: Any])?["sha256"] as? String == Native29Mulch6DiagnosticContext.contractSHA256,
              (lineage["unchangedRecords"] as? [Any])?.count == 2851,
              (lineage["unchangedRootSHA256"] as? [String: Any])?.count == 67,
              lineage["compiledCapabilitiesMinted"] as? Bool == false,
              lineage["oldAuthorityReusedAsChild"] as? Bool == false,
              lineage["qualityAndDefaultBindingsUnchanged"] as? Bool == true,
              lineage["allOwnerCameraTargetPhysicsAnd33GateValuesUnchanged"] as? Bool == true else {
            throw Native29DiagnosticContextError.invalidPermit("bunker12 parent lineage")
        }
        // Exact child and lineage pins bind the independently reviewed 43-op
        // descendant. Retained capabilities are prepared once for this child;
        // no parent manifest parse or per-material whole-candidate rehash.
        let ceilingLineage = try Data(contentsOf: Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: "ceiling_proposed_context_lineage_r1.json"))
        guard let l = try JSONSerialization.jsonObject(with: ceilingLineage) as? [String: Any],
              (l["parentManifest"] as? [String: Any])?["sha256"] as? String == Native29Bunker12DiagnosticContext.manifestSHA256,
              (l["parentActualSwiftContract"] as? [String: Any])?["sha256"] as? String == Native29Bunker12DiagnosticContext.contractSHA256,
              (l["childManifest"] as? [String: Any])?["sha256"] as? String == Native29CeilingRampDiagnosticContext.manifestSHA256,
              l["appDiagnosticContractProduced"] as? Bool == false, l["compiledCapabilityMinted"] as? Bool == false,
              l["runtimeResourceCount"] as? Int == 1003 else { throw Native29DiagnosticContextError.invalidPermit("ceiling parent lineage") }
        // Pinned child + literal delta/unchanged-record lineage were checked
        // against every parent value before registration. No second 128 MB
        // parent parse or arbitrary JSON-derived capability is performed here.
        let porchLineage = try Data(contentsOf: Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: "porch_lineage.json"))
        guard let pl = try JSONSerialization.jsonObject(with: porchLineage) as? [String:Any],
              (pl["parent"] as? [String:Any])?["sha256"] as? String == Native29CeilingRampDiagnosticContext.manifestSHA256,
              (pl["parentActualContract"] as? [String:Any])?["sha256"] as? String == Native29CeilingRampDiagnosticContext.contractSHA256,
              (pl["child"] as? [String:Any])?["sha256"] as? String == Native29PorchDiagnosticContext.manifestSHA256,
              (pl["unchangedOriginalRecords"] as? [Any])?.count == 3342,
              pl["allUnselectedParentValuesPreserved"] as? Bool == true,
              pl["compiledCapabilityMinted"] as? Bool == false,
              pl["appDiagnosticContractProduced"] as? Bool == false else { throw RangePorchDiagnosticError.invalid("porch-parent-lineage") }
        let manifestData = try Data(contentsOf: Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: "mobile_manifest.json"), options: .mappedIfSafe)
        let physicsData = try Data(contentsOf: Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: "physics/range_scene_native29.json"), options: .mappedIfSafe)
        guard manifestData.count == 128_922_189, RangeCanonicalWire.sha256Hex(manifestData) == manifestSHA256,
              physicsData.count == 1_930_582, RangeCanonicalWire.sha256Hex(physicsData) == Native29RangeSourceContext.physicsSHA256 else {
            throw Native29DiagnosticContextError.identityMismatch("ceiling manifest/physics bytes")
        }
        // Constructor is fileprivate in this exact context source. No caller
        // JSON flag, userInfo string or OS argument can manufacture the token.
        let modelData = try Data(contentsOf: Native29DiagnosticContext.safeResourceURL(rootURL: rootURL, path: "source_floor_models.json"))
        let floorModels = try decodePinnedFloorModels(modelData)
        let visual = try RangeSourceFloorManifestPermit.decodeExact(manifestData, models: floorModels)
        let scene = try Native29RangeScene.decode(data: physicsData)
        guard visual.physicsScenePath == "physics/range_scene_native29.json", visual.source.blendSHA256 == Native29RangeSourceContext.geometrySourceSHA256,
              scene.id == "ops-private-range-pass29-native29", scene.cameraPresets.count >= 5 else { throw Native29DiagnosticContextError.identityMismatch("ceiling source pair") }
        let source = Native29RangeSourceContext(rootPath: rootURL.path, visualManifest: visual, sceneManifest: scene,
            visualManifestSHA256: manifestSHA256, physicsSHA256: Native29RangeSourceContext.physicsSHA256)
        let manifest = source.visualManifest
        guard manifest.wholeCandidateReconciliationV28?.isProductionRuntimeAdmitted != true else {
            throw Native29DiagnosticContextError.productionAdmissionWasNotBlocked
        }
        let pending = Native29DiagnosticPermit.pendingSparseRowIDs(in: manifest)
        guard pending == permit.pendingSparseRowIDs,
              Native29DiagnosticPermit.runtimeClosureDigest(pending) == pendingRowsSHA256 else {
            throw Native29DiagnosticContextError.pendingIDsMismatch
        }
        let ids = Set(permit.runtimeResourceIDs)
        guard ids.isSubset(of: Set(manifest.resources.map(\.id))),
              manifest.resources.filter({ ids.contains($0.id) }).allSatisfy({ permit.admits(resource: $0) }) else {
            throw Native29DiagnosticContextError.invalidPermit("bunker12 runtime qualification")
        }
        let (count, bytes) = try Native29DiagnosticContext.validateRuntimeClosure(
            rootURL: rootURL, manifest: manifest, resourceIDs: ids)
        try Task.checkCancellation()
        return try Self(source: source, permit: permit, runtimeResourceCount: count, runtimeResourceBytes: bytes, floorModels: floorModels)
    }


    private static func floorAuthority(for manifest: RangeBakedAssetManifest, representation: String, permit: Native29DiagnosticPermit, models: [RangeSourceFloorModelBinding]) throws -> RangeSourceFloorDiagnosticAuthority {
        // Raw child, table, receiver policy and full inverse-parent delta are
        // byte pinned before this private construction. Camera composition is
        // the sole constrained derivative and receives a distinct identity.
        let revision = ["source-floor-v1", representation, manifestSHA256, contractSHA256,
            pairIdentitySHA256, runtimeClosureSHA256, "6579591dc7a68cd084952ea4357f43757da427553c53e07ace21a37bae1879cb",
            "cd3e68dfec8efaf1fc8cf0c38ae05bd26c62f36af99eb7f10a3fc406532595c9"].joined(separator: "|")
        return try RangeSourceFloorDiagnosticAuthority(revision: revision, manifest: manifest,
            permittedResourceIDs: Set(permit.runtimeResourceIDs), models: models)
    }

    private static func porchAuthority(for manifest: RangeBakedAssetManifest, representation: String, permit: Native29DiagnosticPermit) throws -> RangePorchDiagnosticAuthority {
        let rows: [(String, Int, String, UInt64, Set<String>)] = [
            ("c7099dc8381a334b", 0, "3ee4b990fa8899a25bef01683cfdd59d057f4fca727c4fcfc51094636975c25f", 0x4086b609b34ec6da, ["obj-verandaroofrafter-00-4909", "obj-verandaroofrafter-03-4912", "obj-verandaroofrafter-06-4915"]),
            ("20b8eb184f8f8982", 1, "386a53f8cda8bd4dd470c8299323efe6105b98b73fdc10b94200fa8a9ebd7257", 0x40832856ee306a46, ["obj-verandaroofrafter-01-4910", "obj-verandaroofrafter-04-4913"]),
            ("056a26e6da3a8cca", 2, "a6359880bf6e6b490a088c5cc57fa54961f64d9d9060034e6677f38c922201db", 0x4084d1ac73fa87be, ["obj-verandaroofrafter-02-4911", "obj-verandaroofrafter-05-4914"])
        ]
        let resources=Dictionary(uniqueKeysWithValues:manifest.resources.map { ($0.id,$0) })
        let materials=Dictionary(uniqueKeysWithValues:manifest.materials.map { ($0.id,$0) })
        let revision="porch-native-pbr-exact-camera-deterministic-light-v3|" + representation + "|nativeColorManagedBaseColorPBRApproximationV1|nativeImportedNormalV1|45a0916e6074a6ab138c9ea6defa9120805e1f01f23b1c6d7848caddc1be77b9"
        var variants:[RangeResolvedPorchVariant]=[]
        for (suffix,index,sha,maximum,owners) in rows {
            let prototypeID="prototype-"+suffix, modelID="model-"+prototypeID+"-porch-st-r2"
            guard let p=manifest.prototypes.first(where:{$0.id==prototypeID}), let model=resources[modelID],
                  model.kind == .model, model.sha256==sha, model.path=="models/porchtimber/r2/"+prototypeID+"-canonical-st.usdz",
                  model.triangleCount==108, model.estimatedDecodedBytes==27_216, model.submissionCount==1,
                  model.dependencies.isEmpty, model.auxiliaryUV0==nil, model.roofFrame==nil,
                  Set(manifest.cells.flatMap(\.instances).filter{$0.prototypeID==prototypeID}.map(\.id))==owners else {
                throw RangePorchDiagnosticError.invalid("porch-model-owner-scope")
            }
            for profile in ["performance","balanced"] {
                let lodID=profile=="performance" ? RangePorchDiagnosticContract.performanceLOD : RangePorchDiagnosticContract.balancedLOD
                let matID="mat-pass23-porchtimber-\(index)-00\(87+index)-porch-\(profile)-srgb16-r2"
                let mapID="tex-"+prototypeID+"-porch-"+profile+"-srgb16-r2"
                guard let lod=p.lods.first(where:{$0.id==lodID}), let material=materials[matID], let map=resources[mapID],
                      lod.resourceID==modelID, lod.triangleCount==108,
                      lod.minProjectedPixels.bitPattern==0x4034a15f9564a9fb, lod.maxProjectedPixels?.bitPattern==maximum,
                      lod.profileIDs==[profile], lod.textureTier==(profile=="performance" ? "sourceBaseColor512":"sourceBaseColor1k"),
                      p.lodMaterialBindings[lodID]==["slot0":matID], material.mode == .pbr, material.opacityMode == "opaque",
                      material.shaderRecipeID==nil, material.textureCoordinates==nil,
                      material.mapResourceIDs==["baseColorResourceID":mapID],
                      material.scalarParameters["Roughness"]==0.6100000143051147, material.scalarParameters["Metallic"]==0,
                      material.scalarParameters["Alpha"]==1,
                      map.kind == .texture, map.width==(profile=="performance" ? 512:1024), map.height==map.width,
                      map.mipLevels==1, map.channels==4, map.colorSpace=="sRGB", map.semantic=="baseColor",
                      map.estimatedDecodedBytes==(profile=="performance" ? 5_592_400:22_369_616), map.dependencies.isEmpty else {
                    throw RangePorchDiagnosticError.invalid("porch-profile-pbr-record")
                }
                let slot=RangePorchSlotObservation(path:"/Prototype",materialName:"slot_0000_Pass23_PorchTimber_\(index)__0",localIndex:0)
                let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
                let identity=revision+"|"+manifestSHA256+"|"+contractSHA256+"|"+RangeCanonicalWire.sha256Hex(try encoder.encode(model))+"|"+material.sourceMaterialClosureDigest(resourcesByID:resources)+"|"+RangeCanonicalWire.sha256Hex(try encoder.encode(lod))
                variants.append(.init(prototypeID:prototypeID,profileID:profile,ownerIDs:owners,model:model,texture:map,material:material,lod:lod,slot:slot,preparationIdentity:identity))
            }
        }
        return RangePorchDiagnosticAuthority(revision:revision,manifest:manifest,permittedResourceIDs:Set(permit.runtimeResourceIDs),variants:variants)
    }

    private static let rampClosures = [
        "mat-ceilingtimber1-rampweight-slot0-r1": "c20b6e83e9f29c79787d42e7abe0669a9b78bc8dd95dc9b26599d5240f771fe3",
        "mat-ceilingtimber1-rampweight-slot1-r1": "8520a9c777499679d009d7e5de3a37154008ede097fa48b84b93eea20e1fc46a",
        "mat-ceilingtimber1-rampweight-slot2-r1": "33f7b29757116537868a2942469df4cbc1cf2411f81c98a4517e436468259c95"
    ]
    // Exact native import observation for this immutable carrier only. These
    // provenance identities are compiled values, never runtime evidence leases.
    private static let observedCarrierSHA256 = "8e4edbdc62dd000792952cc4971b471bdb3ae5059fd2c2e24a4b1bf682614df3"
    private static let observedImportReceiptSHA256 = "2a9fc67cff08c8528012b4722e2e273bce13d2245342cf59f72095a6b5142caf"
    private static let observedSlots: [RangeRampSlotExpectation] = [
        .init(observation: .init(path: "/Prototype", materialName: "slot_0000_Pass23_CeilingTimber_0__0", localIndex: 0), sourceSlot: 0, materialID: "mat-ceilingtimber1-rampweight-slot0-r1"),
        .init(observation: .init(path: "/Prototype", materialName: "slot_0001_Pass23_CeilingTimber_1__1", localIndex: 1), sourceSlot: 1, materialID: "mat-ceilingtimber1-rampweight-slot1-r1"),
        .init(observation: .init(path: "/Prototype", materialName: "slot_0002_Pass23_CeilingTimber_2__2", localIndex: 2), sourceSlot: 2, materialID: "mat-ceilingtimber1-rampweight-slot2-r1")
    ]
    private static func rampAuthority(for manifest: RangeBakedAssetManifest, representation: String, permit: Native29DiagnosticPermit) throws -> RangeSourceRampWeightAuthority {
        guard let p = manifest.prototypes.first(where: {$0.id == "prototype-7715e034f91e28fe"}),
              let lod = p.lods.first(where: {$0.id == "ceiling-rampweight-pb-r1"}),
              lod.minProjectedPixels.bitPattern == 0x40535a318357ac6a,
              lod.maxProjectedPixels?.bitPattern == 0x40a6b23b7342b521 else { throw RangeSourceRampWeightError.invalid("ceiling exact domain") }
        guard lod.resourceID == "model-ceilingtimber1-rampweight-r1-7715e034f91e28fe",
              let carrier = manifest.resources.first(where: { $0.id == lod.resourceID }),
              carrier.kind == .model,
              carrier.path == "models/ceilingtimber1-rampweight-r1/prototype-7715e034f91e28fe.ceiling-atlas.usdz",
              carrier.sha256 == observedCarrierSHA256 else { throw RangeSourceRampWeightError.invalid("ceiling observed carrier") }
        let revision = "porch-pbr-retained-ceiling-native-slots-v1|" + representation + "|" + observedCarrierSHA256
            + "|" + observedImportReceiptSHA256 + "|nativeImportedNormalV1"
        return RangeSourceRampWeightAuthority(revision: revision,
            manifestSHA256: manifestSHA256, physicsSHA256: Native29RangeSourceContext.physicsSHA256,
            contractSHA256: contractSHA256, closureSHA256: runtimeClosureSHA256, admittedManifest: manifest,
            materialClosureDigests: rampClosures, selectedLOD: lod, slotExpectations: observedSlots, permittedResourceIDs: Set(permit.runtimeResourceIDs))
    }

    private static func fixtureModels(in manifest: RangeBakedAssetManifest) throws -> [String: FixtureModel] {
        // The manifest is already authenticated by compiled byte identity.
        // Derive the limited fixture set from that immutable representation;
        // callers cannot supply another manifest or add an eligible model.
        let materials = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        var result: [String: FixtureModel] = [:]
        for prototype in manifest.prototypes {
            guard let lod = prototype.lods.first(where: { $0.id == "static-normal-pb-r1" }) else { continue }
            guard Set(lod.profileIDs ?? []) == ["performance", "balanced"],
                  lod.textureTier == "mobile1k", lod.minProjectedPixels == 0, lod.maxProjectedPixels == nil,
                  let model = resources[lod.resourceID], model.kind == .model,
                  model.auxiliaryUV0 == nil, model.roofFrame == nil,
                  let slots = prototype.lodMaterialBindings[lod.id], !slots.isEmpty,
                  result[lod.resourceID] == nil else {
                throw Native29DiagnosticContextError.invalidPermit("static17 fixture model")
            }
            var maps = Set<String>()
            for id in Set(slots.values) {
                guard let material = materials[id], material.mode == .pbr,
                      material.shaderRecipeID == nil, material.shaderContractID == nil,
                      material.sourceImageGrade == nil,
                      Set(material.mapResourceIDs.keys) == ["normalResourceID"] else {
                    throw Native29DiagnosticContextError.invalidPermit("static17 fixture material")
                }
                maps.formUnion(rangeConsumedResourceIDs(for: material))
            }
            for id in maps {
                guard let texture = resources[id], texture.textureDecode != nil else {
                    throw Native29DiagnosticContextError.invalidPermit("static17 fixture texture")
                }
                try RangeTextureDecodeContract.validateExplicitPolicy(texture)
            }
            result[lod.resourceID] = FixtureModel(prototypeID: prototype.id, lodID: lod.id,
                materialBindings: slots, mapResourceIDs: maps)
        }
        guard result.count == 17, result.values.reduce(0, { $0 + $1.materialBindings.count }) == 25,
              Set(result.values.flatMap(\.mapResourceIDs)).count == 17 else {
            throw Native29DiagnosticContextError.invalidPermit("static17 fixture scope")
        }
        return result
    }

    private static func authority(for manifest: RangeBakedAssetManifest, representation: String) throws -> RangeSourceImageGradeAuthority {
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let materials = manifest.materials.filter { $0.sourceImageGrade != nil }
        guard Set(materials.map(\.id)) == Set(canonicalBindings.keys) else {
            throw RangeSourceImageGradeError.authorityMismatch("static17-material-set")
        }
        var closure: [String: String] = [:]
        for material in materials {
            let binding = try RangeSourceImageGradeResolver.resolve(material: material, resourcesByID: resources,
                expectedModelIDs: RangeSourceImageGradeResolver.modelCoverage(materialID: material.id, manifest: manifest))
            guard binding.digest == canonicalBindings[material.id] else {
                throw RangeSourceImageGradeError.authorityMismatch(material.id)
            }
            closure[material.id] = material.sourceMaterialClosureDigest(resourcesByID: resources)
        }
        return RangeSourceImageGradeAuthority(revision: "source-floor-v1|" + representation,
            manifestSHA256: manifestSHA256, physicsSHA256: Native29RangeSourceContext.physicsSHA256,
            contractSHA256: contractSHA256, closureSHA256: producerClosureSHA256,
            admittedManifest: manifest, materialClosureDigests: closure)
    }

    private static func normalAuthority(for manifest: RangeBakedAssetManifest, representation: String) throws -> RangeSourceNormalMapAuthority {
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let materials = manifest.materials.filter { $0.sourceNormalMap != nil || $0.shaderRecipeID == RangeSourceNormalMapContract.recipeID }
        guard materials.count == 1, let material = materials.first, material.id == ballMaterialID,
              RangeSourceImageGradeResolver.modelCoverage(materialID: material.id, manifest: manifest) == [ballModelID] else {
            throw RangeSourceNormalMapError.authorityMismatch("ball92-material-model-coverage")
        }
        try RangeSourceNormalMapContract.validate(material: material, resourcesByID: resources)
        let bytes = try RangeSourceNormalMapCanonical.bytes(binding: material.sourceNormalMap,
            mapResourceIDs: material.mapResourceIDs, resourcesByID: resources)
        guard bytes.count == 345, RangeCanonicalWire.sha256Hex(bytes) == "f14d5b56717e90aab231f6c6bb3a2e2ba6f4a6131e300e94f95f31f542a1d9d2" else {
            throw RangeSourceNormalMapError.authorityMismatch("ball92-canonical")
        }
        return RangeSourceNormalMapAuthority(revision: "source-floor-v1|" + representation,
            manifestSHA256: manifestSHA256, physicsSHA256: Native29RangeSourceContext.physicsSHA256,
            contractSHA256: contractSHA256, closureSHA256: producerClosureSHA256,
            sourceObservationSHA256: sourceObservationSHA256, sourceJoinSHA256: sourceJoinSHA256,
            admittedManifest: manifest, materialClosureDigests: [material.id: material.sourceMaterialClosureDigest(resourcesByID: resources)])
    }

    private static func ballFixture(in manifest: RangeBakedAssetManifest) throws -> FixtureModel {
        guard let prototype = manifest.prototypes.first(where: { $0.id == "prototype-2b829c5856b58372" }),
              let lod = prototype.lods.first(where: { $0.id == "ball92-normal-pb-r1" }),
              lod.resourceID == ballModelID, lod.triangleCount == 760,
              Set(lod.profileIDs ?? []) == ["performance", "balanced"], lod.textureTier == "mobile1k",
              lod.minProjectedPixels == 0, lod.maxProjectedPixels == nil,
              prototype.lodMaterialBindings[lod.id] == ["slot0": ballMaterialID],
              manifest.cells.flatMap(\.instances).filter({ $0.prototypeID == prototype.id }).count == 92 else {
            throw Native29DiagnosticContextError.invalidPermit("ball92 fixture scope")
        }
        let materials = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        var visited = Set<String>(), maps = Set<String>()
        func visit(_ id: String) throws {
            guard visited.insert(id).inserted else { return }
            guard let material = materials[id] else { throw Native29DiagnosticContextError.invalidPermit("ball92 fixture dependency") }
            maps.formUnion(rangeConsumedResourceIDs(for: material))
            for child in material.slotBindings.values { try visit(child) }
        }
        try visit(ballMaterialID)
        guard maps == ["tex-ball92-normal-none-r1-c69dc2c1562179ff6",
                       "tex-sha256c69dc2c1562179ff613fab8ccd6ee9e1eace347395870c84aa23708e8beb770e-png-normal"] else {
            throw Native29DiagnosticContextError.invalidPermit("ball92 recursive maps")
        }
        // The preserved slotBindings link is provenance. The runtime collector
        // and this constructor consume only the selected material's direct map.
        // Both records remain in the exact package/contract closure above.
        let consumed = rangeConsumedResourceIDs(for: materials[ballMaterialID]!)
        return FixtureModel(prototypeID: prototype.id, lodID: lod.id,
            materialBindings: ["slot0": ballMaterialID], mapResourceIDs: consumed)
    }

    private static let planterCoverage: [(String, String, String)] = [
        ("prototype-c151c822ddda0cb1", "model-prototype-c151c822ddda0cb1-fourimage-pb-r1", "mat-planter-box-02-003-0186-fourimage-r1"),
        ("prototype-c5146611aff0a603", "model-prototype-c5146611aff0a603-fourimage-pb-r1", "mat-planter-box-02-0183-fourimage-r1"),
        ("prototype-d3b73731e03b163c", "model-prototype-d3b73731e03b163c-fourimage-pb-r1", "mat-planter-box-02-001-0184-fourimage-r1"),
        ("prototype-deb245016e5a4549", "model-prototype-deb245016e5a4549-fourimage-pb-r1", "mat-planter-box-02-004-0187-fourimage-r1"),
        ("prototype-fd4c831552400840", "model-prototype-fd4c831552400840-fourimage-pb-r1", "mat-planter-box-02-002-0185-fourimage-r1"),
    ]
    private static func planterModels(in manifest: RangeBakedAssetManifest) throws -> [String: FixtureModel] {
        let materials = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        var result: [String: FixtureModel] = [:]
        for (prototypeID, modelID, materialID) in planterCoverage {
            guard let prototype = manifest.prototypes.first(where: { $0.id == prototypeID }),
                  let lod = prototype.lods.first(where: { $0.id == "source-four-image-pb-r1" }),
                  lod.resourceID == modelID, lod.triangleCount == 10944,
                  Set(lod.profileIDs ?? []) == ["performance", "balanced"], lod.textureTier == "mobile1k",
                  lod.minProjectedPixels == 0, lod.maxProjectedPixels == nil,
                  prototype.lodMaterialBindings[lod.id] == ["slot0": materialID],
                  let model = resources[modelID], model.estimatedDecodedBytes == 2_757_888,
                  model.auxiliaryUV0 == nil, model.roofFrame == nil,
                  let material = materials[materialID] else {
                throw RangeSourceFourImageError.authorityMismatch("planter5 model/slot")
            }
            result[modelID] = FixtureModel(prototypeID: prototypeID, lodID: lod.id,
                materialBindings: ["slot0": materialID], mapResourceIDs: rangeConsumedResourceIDs(for: material))
        }
        let families = Set(planterCoverage.map { $0.0 })
        guard manifest.cells.flatMap(\.instances).filter({ families.contains($0.prototypeID) }).count == 10,
              Set(result.values.flatMap(\.mapResourceIDs)).count == 4 else {
            throw RangeSourceFourImageError.authorityMismatch("planter5 scope")
        }
        return result
    }
    public static let chairModelID = "model-prototype-4ff979a189da59d3-fourimage-pb-r1"
    public static let chairMaterialID = "mat-outdoor-table-chair-set-01-chair-0157-fourimage-r1"
    public static let tableMaterialID = "mat-outdoor-table-chair-set-01-table-0158-fourimage-r1"
    private static let chairCanonical = [
        chairMaterialID: "da13b562d2846b6351929519e5f1b2adc1c4d8bc51310dc02fd26c3be43ec071",
        tableMaterialID: "c046993c319a914a6f7b5057814d28cace82b7938c1b493be799aac6194ae56a"
    ]
    private static func chairModels(in manifest: RangeBakedAssetManifest) throws -> [String: FixtureModel] {
        let slots = ["slot0": chairMaterialID, "slot1": tableMaterialID]
        let materials = Dictionary(uniqueKeysWithValues: manifest.materials.map { ($0.id, $0) })
        guard let prototype = manifest.prototypes.first(where: { $0.id == "prototype-4ff979a189da59d3" }),
              let lod = prototype.lods.first(where: { $0.id == "source-four-image-pb-r1" }),
              lod.resourceID == chairModelID, lod.triangleCount == 9828,
              Set(lod.profileIDs ?? []) == ["performance", "balanced"], lod.textureTier == "mobile1k",
              lod.minProjectedPixels == 0, lod.maxProjectedPixels == nil,
              prototype.lodMaterialBindings[lod.id] == slots,
              let model = manifest.resources.first(where: { $0.id == chairModelID }),
              model.estimatedDecodedBytes == 2_476_656, model.submissionCount == 2,
              model.auxiliaryUV0 == nil, model.roofFrame == nil,
              let chair = materials[chairMaterialID], let table = materials[tableMaterialID] else {
            throw RangeSourceFourImageError.authorityMismatch("chair4 model/slots")
        }
        let chairMaps = rangeConsumedResourceIDs(for: chair), tableMaps = rangeConsumedResourceIDs(for: table)
        let owners = manifest.cells.flatMap(\.instances).filter { $0.prototypeID == prototype.id }
        guard chairMaps.count == 4, tableMaps.count == 4, chairMaps.isDisjoint(with: tableMaps),
              Set(owners.map(\.id)) == ["obj-outdoortablechairset01-clubhouse-00-2228",
                "obj-outdoortablechairset01-clubhouse-02-2230", "obj-outdoortablechairset01-clubhouse-03-2231",
                "obj-outdoortablechairset01-clubhouse-04-2232"] else {
            throw RangeSourceFourImageError.authorityMismatch("chair4 owner/map scope")
        }
        return [chairModelID: FixtureModel(prototypeID: prototype.id, lodID: lod.id,
            materialBindings: slots, mapResourceIDs: chairMaps.union(tableMaps))]
    }

    private static func fourImageAuthority(for manifest: RangeBakedAssetManifest, representation: String) throws -> RangeSourceFourImagePBRAuthority {
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let materials = manifest.materials.filter { $0.sourceFourImagePBR != nil || $0.shaderRecipeID == RangeSourceFourImagePBRContract.recipeID }
        guard Set(materials.map(\.id)) == Set(planterCoverage.map { $0.2 }).union(chairCanonical.keys) else {
            throw RangeSourceFourImageError.authorityMismatch("chair4 retained/new material set")
        }
        _ = try planterModels(in: manifest)
        _ = try chairModels(in: manifest)
        var closures: [String: String] = [:]
        for material in materials {
            try RangeSourceFourImagePBRContract.validate(material: material, resourcesByID: resources)
            let bytes = try RangeSourceFourImagePBRCanonical.bytes(binding: material.sourceFourImagePBR,
                mapResourceIDs: material.mapResourceIDs, resourcesByID: resources)
            let newMaterial = chairCanonical[material.id]
            let modelID = newMaterial == nil ? planterCoverage.first(where: { $0.2 == material.id })?.1 : chairModelID
            guard bytes.count == (newMaterial == nil ? 6175 : 6205),
                  RangeCanonicalWire.sha256Hex(bytes) == (newMaterial ?? "26edc72dd893b27ae18dba54db72808e80c0e788c7ca686a39b5e76458628f06"),
                  let modelID,
                  RangeSourceImageGradeResolver.modelCoverage(materialID: material.id, manifest: manifest) == [modelID] else {
                throw RangeSourceFourImageError.authorityMismatch("chair4 canonical/model")
            }
            closures[material.id] = material.sourceMaterialClosureDigest(resourcesByID: resources)
        }
        return RangeSourceFourImagePBRAuthority(revision: "source-floor-v1|" + representation,
            manifestSHA256: manifestSHA256, physicsSHA256: Native29RangeSourceContext.physicsSHA256,
            contractSHA256: contractSHA256, closureSHA256: producerClosureSHA256,
            sourceObservationSHA256: "4fdecdc92dd1c597452e9adf2faeb37322af0604e1aa74c80e309aee47c22655",
            sourceJoinSHA256: "332e79cc55826f23258bf841a3c81388c35ceffc15cc3e8bba8967194d7e7a20",
            admittedManifest: manifest, materialClosureDigests: closures)
    }

    public static let mulchMaterialID = "mat-clubhouse-mulch-linear-diagnostic-r1"
    public static let mulchSourceObservationSHA256 = "40287048d85f35bddf2c30d494b9fd7fed06acde3b502791bcc16a1ff46f6123"
    public static let mulchSourceJoinSHA256 = "bb2b4d250f8a29469e484ba03cef4a543b7f3607bb82d7e4f887bb7972469b75"
    public static let mulchSourceConfigurationSHA256 = "df5714c85d5afb5e9762281503a0c48a9f65dadb22d32a3aee50c454a0821f62"
    private static let mulchCoverage: [(prototype: String, model: String, owner: String, digest: String)] = [
        ("prototype-3d0f19e6bc9e9e73", "model-prototype-3d0f19e6bc9e9e73-mulch-linear-pb-r1", "obj-pass26-mulch-west-wing-4372", "c48daa3edf5129ffe844a63cfd9e6595b71091c8ae12356f73952634f51f08a0"),
        ("prototype-4999482722d14be8", "model-prototype-4999482722d14be8-mulch-linear-pb-r1", "obj-pass26-mulch-east-wing-4371", "494fd3ccfdf034805c0a03a491c9c23c755205f2579af1f2907dc3663e37eed2"),
        ("prototype-83ff27c85b234370", "model-prototype-83ff27c85b234370-mulch-linear-pb-r1", "obj-pass27-mulch-west-inner-4374", "fe82693439577936f09b4cb53a7a7a2f0c59fa88badbc1634ed564dacad12edd"),
        ("prototype-e7c16a4bd3b3d513", "model-prototype-e7c16a4bd3b3d513-mulch-linear-pb-r1", "obj-pass24-mulch-arrival-west-anchor-2619", "6c21253e16311f909431b1471f96cab8caf0c8dec9808b27a6340990eac9b33d"),
        ("prototype-f159d2e00bf13441", "model-prototype-f159d2e00bf13441-mulch-linear-pb-r1", "obj-pass27-mulch-west-approach-4373", "a96da9b4c8ba49b9d7d3dcc844426b8da8b52273dcd54868424da8d05aafd532"),
        ("prototype-f9de6555821cb6c7", "model-prototype-f9de6555821cb6c7-mulch-linear-pb-r1", "obj-pass24-mulch-woodland-anchor-2620", "d748461c0d8d82ba8ad6edcda384bc13294e6de09533e5e3984f0622d9d1b4f2")
    ]
    private static func mulchModels(in manifest: RangeBakedAssetManifest) throws -> [String: FixtureModel] {
        guard let material = manifest.materials.first(where: { $0.id == mulchMaterialID }) else {
            throw RangeMulchLinearDiagnosticError.authorityMismatch("mulch6 material")
        }
        let maps = rangeConsumedResourceIDs(for: material), slots = ["slot0": mulchMaterialID]
        guard maps.count == 3 else { throw RangeMulchLinearDiagnosticError.authorityMismatch("mulch6 direct maps") }
        var result: [String: FixtureModel] = [:]
        for row in mulchCoverage {
            guard let prototype = manifest.prototypes.first(where: { $0.id == row.prototype }),
                  let lod = prototype.lods.first(where: { $0.id == "mulch-linear-pb-r1" }),
                  lod.resourceID == row.model, Set(lod.profileIDs ?? []) == ["performance", "balanced"],
                  lod.textureTier == "mobile1k", lod.minProjectedPixels == 0, lod.maxProjectedPixels == nil,
                  prototype.lodMaterialBindings[lod.id] == slots,
                  let model = manifest.resources.first(where: { $0.id == row.model }),
                  model.triangleCount == lod.triangleCount,
                  try RangeMulchLinearDiagnosticCanonical.modelDigest(model) == row.digest,
                  Set(manifest.cells.flatMap(\.instances).filter { $0.prototypeID == row.prototype }.map(\.id)) == [row.owner] else {
                throw RangeMulchLinearDiagnosticError.authorityMismatch("mulch6 model/owner/slot")
            }
            result[row.model] = FixtureModel(prototypeID: row.prototype, lodID: lod.id,
                materialBindings: slots, mapResourceIDs: maps)
        }
        return result
    }
    private static func mulchAuthority(for manifest: RangeBakedAssetManifest, representation: String) throws -> RangeMulchLinearDiagnosticAuthority {
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let materials = manifest.materials.filter { $0.mulchLinearDiagnostic != nil || $0.shaderRecipeID == RangeMulchLinearDiagnosticContract.recipeID }
        guard materials.count == 1, let material = materials.first, material.id == mulchMaterialID else {
            throw RangeMulchLinearDiagnosticError.authorityMismatch("mulch6 exact material set")
        }
        let fixtures = try mulchModels(in: manifest)
        try RangeMulchLinearDiagnosticContract.validate(material: material, resourcesByID: resources)
        let bytes = try RangeMulchLinearDiagnosticCanonical.bytes(binding: material.mulchLinearDiagnostic,
            mapResourceIDs: material.mapResourceIDs, resourcesByID: resources)
        let closure = material.sourceMaterialClosureDigest(resourcesByID: resources)
        guard bytes.count == 5134,
              RangeCanonicalWire.sha256Hex(bytes) == "da6b39467a893eab8598e6c32b1ade4298c146e8fe6f5f6b59efc70f3e2638af",
              closure == "ee503f4b655a028bec12bc7f6434445a6c2b308473ae3eef4aad705920d33c7e",
              RangeSourceImageGradeResolver.modelCoverage(materialID: material.id, manifest: manifest) == Set(fixtures.keys) else {
            throw RangeMulchLinearDiagnosticError.authorityMismatch("mulch6 canonical/closure/coverage")
        }
        return RangeMulchLinearDiagnosticAuthority(revision: "source-floor-v1|" + representation,
            manifestSHA256: manifestSHA256, physicsSHA256: Native29RangeSourceContext.physicsSHA256,
            contractSHA256: contractSHA256, closureSHA256: producerClosureSHA256,
            sourceObservationSHA256: mulchSourceObservationSHA256, sourceJoinSHA256: mulchSourceJoinSHA256,
            sourceConfigurationSHA256: mulchSourceConfigurationSHA256, admittedManifest: manifest,
            materialClosureDigests: [material.id: closure])
    }

    public static let bunkerMaterialID = "mat-bunker-sand-source-frame-diagnostic-v1"
    private static let bunkerModelDigests: [String: String] = [
        "model-bunker-source-frame-v1-127b015a0354e97c": "9f3d6fbf06bb8cd8dc5c99aefe07af2986130f3c7f088963389569571eab88d1",
        "model-bunker-source-frame-v1-15129c2daaaee331": "d3bcd93f538dddfba697ff7e633b88e07ac887ef463f567e7b545e48d3e14b20",
        "model-bunker-source-frame-v1-2d9ee4707b680379": "bc6e06f35d59c72644c060d4e6cf38c0b4c355d207982ff7922e82943d6ea7f5",
        "model-bunker-source-frame-v1-411d9a10104c095f": "50c6dc0789d8e67012431f930f82ebb404020ee4fc43e2af374ea0a889b885b6",
        "model-bunker-source-frame-v1-4a28a6c72065d43d": "e2dcaccc2a10ea9e1c38f1ac5a77b84f3a3dd0357731c13723ffaa6e312724f5",
        "model-bunker-source-frame-v1-51709978377c714b": "a2a69744eace18224cf507989745938e8e6b8fd5f5408236f50c3b3f85034c87",
        "model-bunker-source-frame-v1-949992a4560a0ed5": "d95f253a94a754a593660ab068e58b80ff2c49d651850078c349c59ba2625a74",
        "model-bunker-source-frame-v1-a229e480b44c857b": "2dc797903c43d649b6c60438cb02893ac6274b36b4026c6de4abfd8411284e7a",
        "model-bunker-source-frame-v1-ae476447592ed9ca": "ea0e041aae9b6e3cbece35d2ef41d1d498cac5ee5bd9baefbcd065db7652debc",
        "model-bunker-source-frame-v1-bb71ff569d3b327a": "d30021c7de953deb733316dae5f2505dc8381383b7fc986fd3a18ac582b872f8",
        "model-bunker-source-frame-v1-db3821f536eec9c0": "2a37f64a2fc0b0933e28fd86fb03996f7cc7238a6a4275005c2af162fe64aa93",
        "model-bunker-source-frame-v1-f379e4b20edd11ca": "9123c27b37b12a9b7b19ec7dd94fdc40efd8c1856b19052d2d697bc8bdf82ad3",
    ]
    private static func bunkerModels(in manifest: RangeBakedAssetManifest) throws -> [String: FixtureModel] {
        guard let material = manifest.materials.first(where: { $0.id == bunkerMaterialID }), let binding = material.sourceBunker,
              Set(binding.models.map(\.resourceID)) == Set(bunkerModelDigests.keys), binding.models.count == 12 else {
            throw RangeSourceBunkerError.authorityMismatch("bunker12 model scope")
        }
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let maps = rangeConsumedResourceIDs(for: material)
        guard maps.count == 4 else { throw RangeSourceBunkerError.authorityMismatch("bunker12 direct maps") }
        var result: [String: FixtureModel] = [:]
        for row in binding.models {
            guard let model = resources[row.resourceID],
                  try RangeSourceBunkerCanonical.modelDigest(model, binding: row) == bunkerModelDigests[row.resourceID],
                  let prototype = manifest.prototypes.first(where: { $0.id == row.prototypeID }),
                  let lod = prototype.lods.first(where: { $0.id == RangeSourceBunkerContract.lodID }),
                  lod.resourceID == row.resourceID,
                  prototype.lodMaterialBindings[lod.id] == ["slot0": bunkerMaterialID],
                  Set(manifest.cells.flatMap(\.instances).filter { $0.prototypeID == row.prototypeID }.map(\.id)) == [row.ownerID] else {
                throw RangeSourceBunkerError.authorityMismatch("bunker12 model/owner/slot")
            }
            result[row.resourceID] = FixtureModel(prototypeID: row.prototypeID, lodID: lod.id,
                materialBindings: ["slot0": bunkerMaterialID], mapResourceIDs: maps)
        }
        return result
    }
    private static func bunkerAuthority(for manifest: RangeBakedAssetManifest, representation: String) throws -> RangeSourceBunkerAuthority {
        let resources = Dictionary(uniqueKeysWithValues: manifest.resources.map { ($0.id, $0) })
        let materials = manifest.materials.filter { $0.sourceBunker != nil || $0.shaderRecipeID == RangeSourceBunkerContract.recipeID }
        guard materials.count == 1, let material = materials.first, material.id == bunkerMaterialID else {
            throw RangeSourceBunkerError.authorityMismatch("bunker12 material scope")
        }
        let fixtures = try bunkerModels(in: manifest)
        try RangeSourceBunkerContract.validate(material: material, resourcesByID: resources)
        let bytes = try RangeSourceBunkerCanonical.bytes(binding: material.sourceBunker,
            mapResourceIDs: material.mapResourceIDs, resourcesByID: resources)
        let closure = material.sourceMaterialClosureDigest(resourcesByID: resources)
        guard bytes.count == 11_749, RangeCanonicalWire.sha256Hex(bytes) == "b604004826e21e302f108b09da51443bfc564fa4f1445844b3cc4cafe1e65255",
              closure == "001a1659faf8e6049dd3e67de0425fa2fad229c4c5d270a655ebd9e96689d28e",
              RangeSourceImageGradeResolver.modelCoverage(materialID: material.id, manifest: manifest) == Set(fixtures.keys) else {
            throw RangeSourceBunkerError.authorityMismatch("bunker12 canonical/closure/coverage")
        }
        let authority = RangeSourceBunkerAuthority(revision: "source-floor-v1|" + representation,
            manifestSHA256: manifestSHA256, physicsSHA256: Native29RangeSourceContext.physicsSHA256,
            contractSHA256: contractSHA256, closureSHA256: producerClosureSHA256,
            admittedManifest: manifest, materialClosureDigests: [material.id: closure])
        _ = try authority.prepare(manifest: manifest)
        return authority
    }

    static func decodePinnedPermit(_ data: Data) throws -> Native29DiagnosticPermit {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == contractByteCount, digest == contractSHA256 else {
            throw Native29DiagnosticContextError.invalidPermit("bunker12 contract bytes")
        }
        let permit = try JSONDecoder().decode(Native29DiagnosticPermit.self, from: data)
        guard permit.schema == Native29DiagnosticPermit.schema,
              permit.diagnosticOnly, permit.productionAdmission == "BLOCKED",
              permit.defaultManifestSHA256 == manifestSHA256,
              permit.physicsSHA256 == Native29RangeSourceContext.physicsSHA256,
              permit.sourceMasterSHA256 == Native29RangeSourceContext.geometrySourceSHA256,
              permit.approvedCSHA256 == Native29RangeSourceContext.cameraSourceSHA256,
              permit.pendingApprovalCount == 33,
              permit.pendingSparseRowIDs.count == 32,
              Set(permit.pendingSparseRowIDs).count == 32,
              Native29DiagnosticPermit.runtimeClosureDigest(permit.pendingSparseRowIDs) == pendingRowsSHA256,
              permit.runtimeResourceIDs.count == 1032,
              Set(permit.runtimeResourceIDs).count == 1032,
              permit.runtimeResourceIDs == permit.runtimeResourceIDs.sorted(),
              Native29DiagnosticPermit.runtimeClosureDigest(permit.runtimeResourceIDs) == runtimeClosureSHA256,
              permit.pointIndexBindingsBound, !permit.optionalV48Promoted, !permit.appAdmissionBypass,
              !permit.sparseAttributeEvidenceRuntimeReadRequired else {
            throw Native29DiagnosticContextError.invalidPermit("bunker12 identity/contract fields")
        }
        return permit
    }
}
#endif

/// Non-public token, with a fileprivate constructor. Only exact bytes checked
/// in the compiled context above can acquire it; ordinary JSON has no switch.
internal final class RangeSourceFloorManifestPermit {
    static let decoderKey = CodingUserInfoKey(rawValue: "Native29SourceFloorExactPermit")!
    let models: [String:RangeSourceFloorModelBinding]
    let rampMaterialIDs: Set<String> = ["mat-ceilingtimber1-rampweight-slot0-r1", "mat-ceilingtimber1-rampweight-slot1-r1", "mat-ceilingtimber1-rampweight-slot2-r1"]
    fileprivate init(models: [RangeSourceFloorModelBinding]) throws {
        guard models.count == 12, Set(models.map(\.resourceID)).count == 12 else { throw RangeSourceFloorDiagnosticError.invalid("floor-permit-models") }
        self.models = Dictionary(uniqueKeysWithValues: models.map { ($0.resourceID,$0) })
    }
    #if DEBUG
    fileprivate static func decodeExact(_ data: Data, models: [RangeSourceFloorModelBinding]) throws -> RangeBakedAssetManifest {
        guard data.count == 128_922_189, RangeCanonicalWire.sha256Hex(data) == Native29SourceFloorDiagnosticContext.manifestSHA256 else { throw RangeSourceFloorDiagnosticError.missingAuthority }
        let decoder = JSONDecoder()
        decoder.userInfo[decoderKey] = try RangeSourceFloorManifestPermit(models: models)
        return try decoder.decode(RangeBakedAssetManifest.self, from: data)
    }
    #endif
}
