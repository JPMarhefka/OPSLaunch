// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

/// Native logical payload layout used by the authenticated EXR factory. The
/// legacy RGBA layout remains the default; the red-scalar value is a distinct
/// identity and is admitted only after the manifest consumer closure selects
/// the source-preserving R-only route.
public enum RangeEffectiveResourceStorageLayout: String, Codable, Equatable, Hashable, Sendable {
    case rgbaV1 = "rgba-native-v1"
    case rawRedScalarV1 = "raw-red-scalar-r-only-v1"
}

/// A checked logical storage floor for one authenticated EXR resource.  This
/// is not an estimate of RealityKit's full renderer allocation (in particular
/// an equirectangular environment may allocate derived IBL/cubemap/SH data).
/// It is the minimum native RGBA storage that the shared EXR factory can
/// construct from the authenticated source and declared mip contract.
public struct RangeEffectiveResourceCost: Equatable, Sendable {
    public let resourceID: String
    public let expectedSHA256: String
    public let decoderPolicyVersion: String
    public let nativeLogicalBytes: Int64
    public let declaredEstimateBytes: Int64
    public let sourcePixelBytes: Int
    public let sourceChannelKind: Int32
    public let width: Int
    public let height: Int
    public let mipLevels: Int
    public let isEnvironmentSourceLowerBound: Bool
    public let nativeStorageLayout: RangeEffectiveResourceStorageLayout
    public let transportPolicyIdentity: String

    public init(resourceID: String,
                expectedSHA256: String,
                decoderPolicyVersion: String,
                nativeLogicalBytes: Int64,
                declaredEstimateBytes: Int64,
                sourcePixelBytes: Int,
                sourceChannelKind: Int32,
                width: Int,
                height: Int,
                mipLevels: Int,
                isEnvironmentSourceLowerBound: Bool,
                nativeStorageLayout: RangeEffectiveResourceStorageLayout = .rgbaV1,
                transportPolicyIdentity: String = RangeOpenEXRTextureTransportPolicy.semanticImportV1.identity) {
        self.resourceID = resourceID
        self.expectedSHA256 = expectedSHA256
        self.decoderPolicyVersion = decoderPolicyVersion
        self.nativeLogicalBytes = nativeLogicalBytes
        self.declaredEstimateBytes = declaredEstimateBytes
        self.sourcePixelBytes = sourcePixelBytes
        self.sourceChannelKind = sourceChannelKind
        self.width = width
        self.height = height
        self.mipLevels = mipLevels
        self.isEnvironmentSourceLowerBound = isEnvironmentSourceLowerBound
        self.nativeStorageLayout = nativeStorageLayout
        self.transportPolicyIdentity = transportPolicyIdentity
    }

    public var effectiveBytes: Int64 {
        max(declaredEstimateBytes, nativeLogicalBytes)
    }
}

public enum RangeEffectiveResourceCostError: Error, Equatable, LocalizedError, Sendable {
    case unknownResource(String)
    case wrongSHA256(String)
    case unsupportedResource(String)
    case metadataMismatch(String)
    case invalidMipLevels(String)
    case arithmeticOverflow(String)
    case invalidOverride(String)

    public var errorDescription: String? {
        switch self {
        case let .unknownResource(id): return "effective cost references unknown resource \(id)"
        case let .wrongSHA256(id): return "effective cost SHA mismatch for \(id)"
        case let .unsupportedResource(id): return "effective cost does not support \(id)"
        case let .metadataMismatch(id): return "effective cost metadata mismatch for \(id)"
        case let .invalidMipLevels(id): return "effective cost mip contract invalid for \(id)"
        case let .arithmeticOverflow(id): return "effective cost arithmetic overflow for \(id)"
        case let .invalidOverride(id): return "effective cost override invalid for \(id)"
        }
    }
}

/// Immutable EXR cost authority prepared from the same authenticated bytes
/// that enter the decoder.  Empty is the source-compatible default for
/// legacy/non-EXR callers; a prepared map is strict about every override it
/// contains and never lowers a manifest estimate.
public struct RangeEffectiveResourceCostMap: Equatable, Sendable {
    public static let empty = RangeEffectiveResourceCostMap(entries: [:])

    private let entries: [String: RangeEffectiveResourceCost]

    public init(entries: [String: RangeEffectiveResourceCost]) {
        self.entries = entries
    }

    public var all: [String: RangeEffectiveResourceCost] { entries }

    public func cost(for resourceID: String) -> RangeEffectiveResourceCost? {
        entries[resourceID]
    }

    public func effectiveBytes(for resource: RangeBakedResource) -> Int64 {
        entries[resource.id]?.effectiveBytes ?? resource.estimatedDecodedBytes
    }

    public func validateBinding(for resource: RangeBakedResource) throws {
        guard let cost = entries[resource.id] else { return }
        _ = try RangeEffectiveResourceCostMap(entries: [resource.id: cost])
            .validated(against: [resource])
    }

    /// Validates the binding without requiring a second source read. Unknown
    /// IDs, wrong SHAs, non-EXR rows, and values below the signed estimate are
    /// rejected before a planner can consume the map.
    public func validated(against resources: [RangeBakedResource]) throws -> Self {
        let resourcesByID = Dictionary(uniqueKeysWithValues: resources.map { ($0.id, $0) })
        for (id, cost) in entries {
            guard let resource = resourcesByID[id] else {
                throw RangeEffectiveResourceCostError.unknownResource(id)
            }
            guard cost.resourceID == id else {
                throw RangeEffectiveResourceCostError.invalidOverride(id)
            }
            guard resource.kind == .texture || resource.kind == .environment,
                  resource.path.lowercased().hasSuffix(".exr") else {
                throw RangeEffectiveResourceCostError.unsupportedResource(id)
            }
            guard resource.sha256.caseInsensitiveCompare(cost.expectedSHA256) == .orderedSame else {
                throw RangeEffectiveResourceCostError.wrongSHA256(id)
            }
            guard cost.decoderPolicyVersion == RangeOpenEXRRuntime.decoderPolicyVersion,
                  cost.nativeLogicalBytes > 0,
                  cost.declaredEstimateBytes == resource.estimatedDecodedBytes,
                  cost.effectiveBytes >= resource.estimatedDecodedBytes,
                  cost.width > 0, cost.height > 0, cost.mipLevels > 0,
                  resource.width.map({ $0 == cost.width }) ?? true,
                  resource.height.map({ $0 == cost.height }) ?? true,
                  resource.mipLevels.map({ $0 == cost.mipLevels }) ?? (cost.mipLevels == 1),
                  cost.isEnvironmentSourceLowerBound == (resource.kind == .environment),
                  cost.sourcePixelBytes == RangeOpenEXRRuntime.halfPixelBytes ||
                  cost.sourcePixelBytes == RangeOpenEXRRuntime.floatPixelBytes,
                  cost.sourceChannelKind == RangeOpenEXRRuntime.yChannelKind ||
                  cost.sourceChannelKind == RangeOpenEXRRuntime.rgbChannelKind ||
                  cost.sourceChannelKind == RangeOpenEXRRuntime.rgbaChannelKind else {
                throw RangeEffectiveResourceCostError.invalidOverride(id)
            }
            let expectedNative: Int64
            do {
                switch cost.nativeStorageLayout {
                case .rgbaV1:
                    expectedNative = try Self.rgbaMipChainBytes(
                        width: cost.width, height: cost.height,
                        pixelBytes: cost.sourcePixelBytes, mipLevels: cost.mipLevels,
                        resourceID: id)
                case .rawRedScalarV1:
                    let scalarSemantics = [
                        "scalar", "roughness", "metallic", "opacity", "emission",
                        "ambientOcclusion", "height"
                    ]
                    guard resource.kind == .texture,
                          scalarSemantics.contains(
                            RangeTextureDecodeContract.canonicalSemantic(resource.semantic ?? "") ?? ""),
                          RangeOpenEXRTransportPolicyResolver.isNonColor(resource.colorSpace),
                          cost.transportPolicyIdentity == RangeOpenEXRTextureTransportPolicy.rawRedScalarV1.identity else {
                        throw RangeEffectiveResourceCostError.invalidOverride(id)
                    }
                    expectedNative = try Self.rawRedMipChainBytes(
                        width: cost.width, height: cost.height,
                        pixelBytes: cost.sourcePixelBytes, mipLevels: cost.mipLevels,
                        resourceID: id)
                }
            } catch {
                throw RangeEffectiveResourceCostError.invalidOverride(id)
            }
            guard expectedNative == cost.nativeLogicalBytes else {
                throw RangeEffectiveResourceCostError.invalidOverride(id)
            }
        }
        return self
    }

    /// Reads every EXR row sequentially, authenticates the exact bytes, then
    /// inspects only the header. Pixel decompression is intentionally absent;
    /// the returned map is a checked logical lower bound for residency.
    public static func prepare(
        manifest: RangeBakedAssetManifest,
        rootURL: URL,
        rawCameraSkyBinding: RangeAuthenticatedRawCameraSkyBinding? = nil,
        diagnosticPermit: Native29DiagnosticPermit? = nil
    ) async throws -> Self {
        let root = rootURL.standardizedFileURL
        var prepared: [String: RangeEffectiveResourceCost] = [:]
        let resources = manifest.resources.filter {
            ($0.kind == .texture || $0.kind == .environment) &&
            $0.path.lowercased().hasSuffix(".exr")
        }.sorted { $0.id < $1.id }
        for resource in resources {
            try Task.checkCancellation()
            let data: Data
            let rawPath = "\(RangeSourceCameraSkyRawContext.namespace)/\(RangeSourceCameraSkyRawContext.sourceFilename)"
            if resource.path == rawPath {
                guard let rawCameraSkyBinding else {
                    throw RangeEffectiveResourceCostError.metadataMismatch(
                        "\(resource.id):raw-camera-sky-binding-missing")
                }
                do {
                    try rawCameraSkyBinding.validate(
                        resource: resource,
                        lighting: manifest.lighting,
                        packageRoot: root,
                        diagnosticPermit: diagnosticPermit)
                } catch {
                    throw RangeEffectiveResourceCostError.metadataMismatch(
                        "\(resource.id):raw-camera-sky-binding:\(error)")
                }
                // This is the exact Data buffer authenticated by the raw
                // context loader. Do not reopen the sibling URL through the
                // package root or create a second hash-then-read boundary.
                data = rawCameraSkyBinding.sourceData
            } else {
                let url = root.appendingPathComponent(resource.path).standardizedFileURL
                guard url.path.hasPrefix(root.path + "/") else {
                    throw RangeEffectiveResourceCostError.unsupportedResource(resource.id)
                }
                do {
                    data = try await RangeOpenEXRRuntime.readAuthenticatedData(
                        at: url, expectedSHA256: resource.sha256)
                } catch {
                    throw RangeEffectiveResourceCostError.metadataMismatch("\(resource.id):\(error)")
                }
            }
            let metadata: RangeOpenEXRMetadata
            do {
                metadata = try RangeOpenEXRRuntime.inspectMetadata(data: data)
            } catch {
                throw RangeEffectiveResourceCostError.metadataMismatch("\(resource.id):\(error)")
            }
            let policy = resource.kind == .texture
                ? RangeOpenEXRTransportPolicyResolver.resolve(
                    resource: resource, materials: manifest.materials).policy
                : .semanticImportV1
            prepared[resource.id] = try make(
                resource: resource, metadata: metadata, transportPolicy: policy)
        }
        return Self(entries: prepared)
    }

    /// Internal constructor used by focused contract tests and by the
    /// authenticated preparation path. It computes only checked RGBA native
    /// mip-chain bytes; no manifest estimate is mutated.
    static func make(resource: RangeBakedResource,
                     metadata: RangeOpenEXRMetadata,
                     transportPolicy: RangeOpenEXRTextureTransportPolicy = .semanticImportV1) throws -> RangeEffectiveResourceCost {
        guard resource.kind == .texture || resource.kind == .environment,
              resource.path.lowercased().hasSuffix(".exr") else {
            throw RangeEffectiveResourceCostError.unsupportedResource(resource.id)
        }
        guard metadata.width > 0, metadata.height > 0,
              metadata.dataWindowMinX == 0, metadata.dataWindowMinY == 0,
              metadata.pixelBytes == RangeOpenEXRRuntime.halfPixelBytes ||
              metadata.pixelBytes == RangeOpenEXRRuntime.floatPixelBytes,
              metadata.channelKind == RangeOpenEXRRuntime.yChannelKind ||
              metadata.channelKind == RangeOpenEXRRuntime.rgbChannelKind ||
              metadata.channelKind == RangeOpenEXRRuntime.rgbaChannelKind,
              resource.width.map({ $0 == metadata.width }) ?? true,
              resource.height.map({ $0 == metadata.height }) ?? true,
              resource.channels.map({ $0 == 4 || $0 == Int(metadata.channelKind) }) ?? true else {
            throw RangeEffectiveResourceCostError.metadataMismatch(resource.id)
        }
        let mipLevels = resource.mipLevels ?? 1
        let maximumMips = try maximumMipLevels(width: metadata.width, height: metadata.height, resourceID: resource.id)
        guard mipLevels > 0, mipLevels <= maximumMips else {
            throw RangeEffectiveResourceCostError.invalidMipLevels(resource.id)
        }
        let nativeLayout: RangeEffectiveResourceStorageLayout
        let nativeBytes: Int64
        switch transportPolicy {
        case .rawRedScalarV1:
            let scalarSemantics = [
                "scalar", "roughness", "metallic", "opacity", "emission",
                "ambientOcclusion", "height"
            ]
            guard resource.kind == .texture,
                  scalarSemantics.contains(
                    RangeTextureDecodeContract.canonicalSemantic(resource.semantic ?? "") ?? ""),
                  RangeOpenEXRTransportPolicyResolver.isNonColor(resource.colorSpace) else {
                throw RangeEffectiveResourceCostError.invalidOverride(resource.id)
            }
            nativeLayout = .rawRedScalarV1
            nativeBytes = try rawRedMipChainBytes(
                width: metadata.width, height: metadata.height,
                pixelBytes: metadata.pixelBytes, mipLevels: mipLevels,
                resourceID: resource.id)
        default:
            nativeLayout = .rgbaV1
            nativeBytes = try rgbaMipChainBytes(
                width: metadata.width, height: metadata.height,
                pixelBytes: metadata.pixelBytes, mipLevels: mipLevels,
                resourceID: resource.id)
        }
        return RangeEffectiveResourceCost(
            resourceID: resource.id,
            expectedSHA256: resource.sha256,
            decoderPolicyVersion: RangeOpenEXRRuntime.decoderPolicyVersion,
            nativeLogicalBytes: nativeBytes,
            declaredEstimateBytes: resource.estimatedDecodedBytes,
            sourcePixelBytes: metadata.pixelBytes,
            sourceChannelKind: metadata.channelKind,
            width: metadata.width,
            height: metadata.height,
            mipLevels: mipLevels,
            isEnvironmentSourceLowerBound: resource.kind == .environment,
            nativeStorageLayout: nativeLayout,
            transportPolicyIdentity: transportPolicy.identity)
    }

    static func maximumMipLevels(width: Int, height: Int, resourceID: String) throws -> Int {
        guard width > 0, height > 0 else {
            throw RangeEffectiveResourceCostError.metadataMismatch(resourceID)
        }
        var dimension = max(width, height)
        var levels = 1
        while dimension > 1 {
            dimension >>= 1
            levels += 1
            guard levels <= 63 else {
                throw RangeEffectiveResourceCostError.invalidMipLevels(resourceID)
            }
        }
        return levels
    }

    static func rgbaMipChainBytes(width: Int, height: Int, pixelBytes: Int,
                                  mipLevels: Int, resourceID: String) throws -> Int64 {
        guard width > 0, height > 0, (pixelBytes == 2 || pixelBytes == 4), mipLevels > 0 else {
            throw RangeEffectiveResourceCostError.metadataMismatch(resourceID)
        }
        let maximum = try maximumMipLevels(width: width, height: height, resourceID: resourceID)
        guard mipLevels <= maximum else {
            throw RangeEffectiveResourceCostError.invalidMipLevels(resourceID)
        }
        var total: Int64 = 0
        for level in 0..<mipLevels {
            let levelWidth = max(1, width >> level)
            let levelHeight = max(1, height >> level)
            let (pixels, pixelsOverflow) = levelWidth.multipliedReportingOverflow(by: levelHeight)
            let (channels, channelsOverflow) = pixels.multipliedReportingOverflow(by: 4)
            let (bytes, bytesOverflow) = channels.multipliedReportingOverflow(by: pixelBytes)
            guard !pixelsOverflow, !channelsOverflow, !bytesOverflow,
                  bytes <= Int(Int64.max) else {
                throw RangeEffectiveResourceCostError.arithmeticOverflow(resourceID)
            }
            let (updated, totalOverflow) = total.addingReportingOverflow(Int64(bytes))
            guard !totalOverflow else {
                throw RangeEffectiveResourceCostError.arithmeticOverflow(resourceID)
            }
            total = updated
        }
        return total
    }

    /// Checked logical bytes for the source-preserving single-channel R mip
    /// chain. Dimensions and source element width are unchanged from the RGBA
    /// route; only the native channel count differs.
    public static func rawRedMipChainBytes(width: Int, height: Int, pixelBytes: Int,
                                           mipLevels: Int, resourceID: String) throws -> Int64 {
        guard width > 0, height > 0,
              (pixelBytes == RangeOpenEXRRuntime.halfPixelBytes ||
               pixelBytes == RangeOpenEXRRuntime.floatPixelBytes), mipLevels > 0 else {
            throw RangeEffectiveResourceCostError.metadataMismatch(resourceID)
        }
        let maximum = try maximumMipLevels(width: width, height: height, resourceID: resourceID)
        guard mipLevels <= maximum else {
            throw RangeEffectiveResourceCostError.invalidMipLevels(resourceID)
        }
        var total: Int64 = 0
        for level in 0..<mipLevels {
            let levelWidth = max(1, width >> level)
            let levelHeight = max(1, height >> level)
            let (pixels, pixelsOverflow) = levelWidth.multipliedReportingOverflow(by: levelHeight)
            let (bytes, bytesOverflow) = pixels.multipliedReportingOverflow(by: pixelBytes)
            guard !pixelsOverflow, !bytesOverflow,
                  bytes <= Int(Int64.max) else {
                throw RangeEffectiveResourceCostError.arithmeticOverflow(resourceID)
            }
            let (updated, totalOverflow) = total.addingReportingOverflow(Int64(bytes))
            guard !totalOverflow else {
                throw RangeEffectiveResourceCostError.arithmeticOverflow(resourceID)
            }
            total = updated
        }
        return total
    }
}
