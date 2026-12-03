// SPDX-License-Identifier: AGPL-3.0-or-later
#if DEBUG
import Foundation
import CryptoKit

/// One immutable representation experiment, private to the DEBUG baseline.
/// The caller must still authenticate the original package and source bytes.
public enum Native29SourceBaselineTexturePilot {
    public static let namespace = "Native29SourceBaselineTexturePilot"
    public static let contextFile = "Native29SourceBaselineTexturePilot.json"
    public static let contextSHA256 = "7d6d0437b3ed67c0ab0b08d784a76242e40a68d5482e1a34ad4a7f85adacc224"
    public static let sourceSHA256 = "cf999e30663267b55b6fab43ca97c1e96176bdc67268e6c25854d53f15267d64"
    public static let sourceID = "tex-sha256\(sourceSHA256)-exr"
    public static let derivativeSHA256 = "f57003f16adfa56a7038f4bf4ed1c316ff03fa9b490201917bb6f01fdba91c98"
    public static let derivativeMember = "derivatives/tex-derivative-sha256\(derivativeSHA256)-rgb-half-none.exr"
    public static let derivativeBytes = 6_308_307
    public static let channelSHA256 = [
        "edd43d58e301bfe9d54be7babc0cbf1eb69ec2744c64f026e313a33fb0c55ad3",
        "54e949ee9adaac82b2a51cb124dc04ba9ec4757aba07ad3e3ec42001d231e0f1",
        "ea83f69f5a5c6efc6d964c34b9c65ed0f9f873e5a493afeef1588ebf8aa2b92a"
    ]
    public enum Failure: Error, Equatable { case sourceIdentity, contextIdentity, derivativeIdentity }

    public static func validate(source: RangeBakedResource, contextData: Data, derivativeData: Data) throws {
        guard source.id == sourceID, source.sha256 == sourceSHA256,
              source.path == "textures/\(sourceID).exr", source.kind == .texture,
              source.semantic == "normal", source.colorSpace == "linear-non-color",
              source.width == 1024, source.height == 1024, source.mipLevels == 11 else {
            throw Failure.sourceIdentity
        }
        guard digest(contextData) == contextSHA256 else { throw Failure.contextIdentity }
        guard derivativeData.count == derivativeBytes, digest(derivativeData) == derivativeSHA256 else {
            throw Failure.derivativeIdentity
        }
    }

    public static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
#endif
