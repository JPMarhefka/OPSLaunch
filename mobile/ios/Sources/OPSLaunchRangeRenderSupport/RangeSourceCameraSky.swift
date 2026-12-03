import Foundation
import OPSLaunchCore
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(ImageIO)
import ImageIO
#endif

/// A typed, resource-pinned, opt-in camera-background recipe. The camera sky
/// is a separate resource from the authored IBL/environment resource: the
/// former is sampled for the visible camera background, while the latter
/// remains the source of world illumination. `provenance` records the
/// analytical source evidence; package-byte authentication still occurs at
/// the loader's existing resource-verification boundary.
public struct RangeBakedSourceCameraSkyProgram: Codable, Equatable, Sendable {
    public let schemaID: String
    public let cameraSkyResourceID: String
    public let cameraSkyResourceSHA256: String
    public let width: Int
    public let height: Int
    public let colorSpace: String
    public let projection: String
    public let rowOrigin: String
    /// Column-major camera-pano-local -> authored source-world basis A.
    public let cameraToSourceAColumnMajor: [Double]
    /// Column-major authored source-world -> RealityKit-native basis Q.
    public let sourceToNativeQColumnMajor: [Double]
    /// The order required by TextureResource.cube(slices:...).
    public let cubeFaceOrder: [String]
    public let cubeFaceMapping: String
    public let provenance: String
    /// Optional pointwise camera-world HDRI grade. Nil is the exact legacy
    /// basis.v1 route; a present grade requires the explicit basis-grade.v2
    /// schema so old manifests cannot silently acquire new semantics.
    public let colorGrade: RangeSourceCameraSkyColorGrade?

    /// Optional raw Blender environment contract. These fields are omitted
    /// from v1/v2 payloads and therefore cannot change their wire or
    /// fingerprint bytes. The raw route is deliberately a single pinned
    /// recipe rather than a general mapping interpreter.
    public let rawProjection: String?
    public let authoredViewExposure: Float?
    public let appliedCameraExposureStops: Float?
    public let exposurePolicy: String?

    public static let expectedSchemaID = "native29.source-camera-sky.basis.v1"
    public static let expectedGradeSchemaID = "native29.source-camera-sky.basis-grade.v2"
    public static let expectedRawSchemaID = "native29.source-camera-sky.raw-blender.v3"
    public static let expectedRawProjection = "blender-environment-equirectangular-v1"
    public static let expectedRawExposurePolicy = "after-grade-camera-stops-v1"
    public static let expectedRawProvenance =
        "blender-gpu-9e2066aef7ef|source-camera-world|mapping-r2"
    public static let expectedColorSpace = "scene-linear-rec709"
    public static let expectedProjection = "equirectangular-uv-v1"
    public static let expectedRowOrigin = "top"
    public static let expectedCubeFaceOrder = ["+X", "-X", "+Y", "-Y", "+Z", "-Z"]
    public static let expectedCubeFaceMapping = "metal-cube-right-handed-v1"
    public static let identityBasis: [Double] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
    public static let expectedRawResourceID = "source.sky"
    public static let expectedRawResourceSHA256 =
        "ded1d56d1f7a7462cced247f53a193b8e4f995d4e53f9f734addcd58cad42eee"
    public static let expectedRawWidth = 2048
    public static let expectedRawHeight = 1024

    public init(schemaID: String? = nil,
                cameraSkyResourceID: String,
                cameraSkyResourceSHA256: String,
                width: Int,
                height: Int,
                colorSpace: String = Self.expectedColorSpace,
                projection: String = Self.expectedProjection,
                rowOrigin: String = Self.expectedRowOrigin,
                cameraToSourceAColumnMajor: [Double],
                sourceToNativeQColumnMajor: [Double],
                cubeFaceOrder: [String] = Self.expectedCubeFaceOrder,
                cubeFaceMapping: String = Self.expectedCubeFaceMapping,
                provenance: String,
                colorGrade: RangeSourceCameraSkyColorGrade? = nil,
                rawProjection: String? = nil,
                authoredViewExposure: Float? = nil,
                appliedCameraExposureStops: Float? = nil,
                exposurePolicy: String? = nil) {
        self.schemaID = schemaID ?? (colorGrade == nil
                                    ? Self.expectedSchemaID
                                    : Self.expectedGradeSchemaID)
        self.cameraSkyResourceID = cameraSkyResourceID
        self.cameraSkyResourceSHA256 = cameraSkyResourceSHA256
        self.width = width
        self.height = height
        self.colorSpace = colorSpace
        self.projection = projection
        self.rowOrigin = rowOrigin
        self.cameraToSourceAColumnMajor = cameraToSourceAColumnMajor
        self.sourceToNativeQColumnMajor = sourceToNativeQColumnMajor
        self.cubeFaceOrder = cubeFaceOrder
        self.cubeFaceMapping = cubeFaceMapping
        self.provenance = provenance
        self.colorGrade = colorGrade
        self.rawProjection = rawProjection
        self.authoredViewExposure = authoredViewExposure
        self.appliedCameraExposureStops = appliedCameraExposureStops
        self.exposurePolicy = exposurePolicy
    }

    private enum CodingKeys: String, CodingKey {
        case schemaID
        case cameraSkyResourceID
        case cameraSkyResourceSHA256
        case width
        case height
        case colorSpace
        case projection
        case rowOrigin
        case cameraToSourceAColumnMajor
        case sourceToNativeQColumnMajor
        case cubeFaceOrder
        case cubeFaceMapping
        case provenance
        case colorGrade
        case rawProjection, authoredViewExposure, appliedCameraExposureStops, exposurePolicy
    }

    /// Preserve the pre-grade v1 wire shape: an absent/nil grade is omitted
    /// rather than encoded as `"colorGrade": null`. This keeps existing
    /// manifests byte-compatible while allowing explicit v2 payloads to carry
    /// the new stage.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaID = try container.decode(String.self, forKey: .schemaID)
        self.cameraSkyResourceID = try container.decode(String.self, forKey: .cameraSkyResourceID)
        self.cameraSkyResourceSHA256 = try container.decode(String.self, forKey: .cameraSkyResourceSHA256)
        self.width = try container.decode(Int.self, forKey: .width)
        self.height = try container.decode(Int.self, forKey: .height)
        self.colorSpace = try container.decode(String.self, forKey: .colorSpace)
        self.projection = try container.decode(String.self, forKey: .projection)
        self.rowOrigin = try container.decode(String.self, forKey: .rowOrigin)
        self.cameraToSourceAColumnMajor = try container.decode([Double].self, forKey: .cameraToSourceAColumnMajor)
        self.sourceToNativeQColumnMajor = try container.decode([Double].self, forKey: .sourceToNativeQColumnMajor)
        self.cubeFaceOrder = try container.decode([String].self, forKey: .cubeFaceOrder)
        self.cubeFaceMapping = try container.decode(String.self, forKey: .cubeFaceMapping)
        self.provenance = try container.decode(String.self, forKey: .provenance)
        self.colorGrade = try container.decodeIfPresent(RangeSourceCameraSkyColorGrade.self,
                                                        forKey: .colorGrade)
        self.rawProjection = try container.decodeIfPresent(String.self, forKey: .rawProjection)
        self.authoredViewExposure = try container.decodeIfPresent(Float.self, forKey: .authoredViewExposure)
        self.appliedCameraExposureStops = try container.decodeIfPresent(Float.self, forKey: .appliedCameraExposureStops)
        self.exposurePolicy = try container.decodeIfPresent(String.self, forKey: .exposurePolicy)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaID, forKey: .schemaID)
        try container.encode(cameraSkyResourceID, forKey: .cameraSkyResourceID)
        try container.encode(cameraSkyResourceSHA256, forKey: .cameraSkyResourceSHA256)
        try container.encode(width, forKey: .width)
        try container.encode(height, forKey: .height)
        try container.encode(colorSpace, forKey: .colorSpace)
        try container.encode(projection, forKey: .projection)
        try container.encode(rowOrigin, forKey: .rowOrigin)
        try container.encode(cameraToSourceAColumnMajor, forKey: .cameraToSourceAColumnMajor)
        try container.encode(sourceToNativeQColumnMajor, forKey: .sourceToNativeQColumnMajor)
        try container.encode(cubeFaceOrder, forKey: .cubeFaceOrder)
        try container.encode(cubeFaceMapping, forKey: .cubeFaceMapping)
        try container.encode(provenance, forKey: .provenance)
        if let colorGrade {
            try container.encode(colorGrade, forKey: .colorGrade)
        }
        if let rawProjection {
            try container.encode(rawProjection, forKey: .rawProjection)
        }
        if let authoredViewExposure {
            try container.encode(authoredViewExposure, forKey: .authoredViewExposure)
        }
        if let appliedCameraExposureStops {
            try container.encode(appliedCameraExposureStops, forKey: .appliedCameraExposureStops)
        }
        if let exposurePolicy {
            try container.encode(exposurePolicy, forKey: .exposurePolicy)
        }
    }

    /// The producer's verified source -> native basis Q=(-y,z,-x), expressed
    /// in column-major storage. A has the same values for the retained
    /// current pano camera, but both matrices remain independently authored.
    public static let verifiedSourceToNativeQColumnMajor: [Double] = [
        0, 0, -1,
        -1, 0, 0,
        0, 1, 0
    ]
    public static let verifiedCameraToSourceAColumnMajor: [Double] =
        verifiedSourceToNativeQColumnMajor

    public func validate() throws {
        // Bound hostile Codable values before doing any dimension arithmetic.
        // The checked multiplication below is a second guard against future
        // callers that relax these limits.
        guard width > 1, height > 1, width <= 16384, height <= 8192 else {
            throw RangeSourceCameraSkyError.invalid("dimensions")
        }
        let expectedWidth = height.multipliedReportingOverflow(by: 2)
        guard !expectedWidth.overflow, width == expectedWidth.partialValue else {
            throw RangeSourceCameraSkyError.invalid("dimensions")
        }
        let legacySchema = (schemaID == Self.expectedSchemaID && colorGrade == nil &&
                            rawProjection == nil && authoredViewExposure == nil &&
                            appliedCameraExposureStops == nil && exposurePolicy == nil) ||
                           (schemaID == Self.expectedGradeSchemaID && colorGrade != nil &&
                            rawProjection == nil && authoredViewExposure == nil &&
                            appliedCameraExposureStops == nil && exposurePolicy == nil)
        let rawSchema = schemaID == Self.expectedRawSchemaID &&
                        colorGrade != nil &&
                        rawProjection == Self.expectedRawProjection &&
                        authoredViewExposure?.isFinite == true &&
                        appliedCameraExposureStops?.isFinite == true &&
                        exposurePolicy == Self.expectedRawExposurePolicy &&
                        cameraToSourceAColumnMajor == Self.identityBasis
        guard legacySchema || rawSchema,
              !cameraSkyResourceID.isEmpty,
              Self.isSHA256(cameraSkyResourceSHA256),
              colorSpace == Self.expectedColorSpace,
              projection == Self.expectedProjection,
              rowOrigin == Self.expectedRowOrigin,
              cubeFaceOrder == Self.expectedCubeFaceOrder,
              cubeFaceMapping == Self.expectedCubeFaceMapping,
              !provenance.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RangeSourceCameraSkyError.invalid("program")
        }
        if let colorGrade {
            try colorGrade.validate()
        }
        if rawSchema {
            guard cameraSkyResourceID == Self.expectedRawResourceID,
                  cameraSkyResourceSHA256.caseInsensitiveCompare(Self.expectedRawResourceSHA256) == .orderedSame,
                  width == Self.expectedRawWidth,
                  height == Self.expectedRawHeight,
                  cameraToSourceAColumnMajor == Self.identityBasis,
                  sourceToNativeQColumnMajor == Self.verifiedSourceToNativeQColumnMajor,
                  colorGrade == .sourceKloppenheim03,
                  provenance == Self.expectedRawProvenance,
                  authoredViewExposure?.bitPattern == Float(1).bitPattern,
                  let appliedCameraExposureStops,
                  [Float(0).bitPattern, Float(1).bitPattern].contains(appliedCameraExposureStops.bitPattern) else {
                throw RangeSourceCameraSkyError.invalid("raw-captured-program")
            }
        }
        try RangeSourceCameraSkyBasisMath.validate(cameraToSourceAColumnMajor, name: "cameraToSourceA")
        try RangeSourceCameraSkyBasisMath.validate(sourceToNativeQColumnMajor, name: "sourceToNativeQ")
        let (pixelCount, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, pixelCount <= Int.max / 4 else {
            throw RangeSourceCameraSkyError.invalid("dimensions-overflow")
        }
    }

    public func validate(expectedResourceID: String,
                         expectedResourceSHA256: String,
                         expectedResourceKind: RangeBakedResourceKind = .environment,
                         actualWidth: Int? = nil,
                         actualHeight: Int? = nil) throws {
        try validate()
        guard expectedResourceKind == .environment,
              cameraSkyResourceID == expectedResourceID,
              cameraSkyResourceSHA256.caseInsensitiveCompare(expectedResourceSHA256) == .orderedSame,
              actualWidth.map({ $0 == width }) ?? true,
              actualHeight.map({ $0 == height }) ?? true else {
            throw RangeSourceCameraSkyError.invalid("resource-pin")
        }
    }

    public func processedDirection(fromNativeDirection native: Vector3D) throws -> Vector3D {
        try validate()
        guard native.isFinite, native.magnitude > 1e-12 else {
            throw RangeSourceCameraSkyError.invalid("direction")
        }
        guard let n = native.normalized() else {
            throw RangeSourceCameraSkyError.invalid("direction")
        }
        let world = try RangeSourceCameraSkyBasisMath.multiplyInverse(sourceToNativeQColumnMajor, n)
        let processed = try RangeSourceCameraSkyBasisMath.multiplyInverse(cameraToSourceAColumnMajor, world)
        guard processed.isFinite, processed.magnitude > 1e-12 else {
            throw RangeSourceCameraSkyError.invalid("processed-direction")
        }
        return processed.normalized()!
    }

    public func nativeDirection(fromProcessedDirection processed: Vector3D) throws -> Vector3D {
        try validate()
        guard processed.isFinite, processed.magnitude > 1e-12 else {
            throw RangeSourceCameraSkyError.invalid("direction")
        }
        guard let normalized = processed.normalized() else {
            throw RangeSourceCameraSkyError.invalid("direction")
        }
        let world = try RangeSourceCameraSkyBasisMath.multiply(cameraToSourceAColumnMajor,
                                                                normalized)
        let native = try RangeSourceCameraSkyBasisMath.multiply(sourceToNativeQColumnMajor, world)
        guard native.isFinite, native.magnitude > 1e-12 else {
            throw RangeSourceCameraSkyError.invalid("native-direction")
        }
        return native.normalized()!
    }

    public func fingerprint() throws -> String {
        try validate()
        let values = [schemaID, cameraSkyResourceID, cameraSkyResourceSHA256,
                      String(width), String(height), colorSpace, projection,
                      rowOrigin, cubeFaceOrder.joined(separator: ","),
                      cubeFaceMapping, provenance]
        var canonical = values.joined(separator: "|")
        canonical += "|A=" + cameraToSourceAColumnMajor.map {
            RangeCanonicalWire.lowercaseHex16($0.bitPattern)
        }.joined(separator: ",")
        canonical += "|Q=" + sourceToNativeQColumnMajor.map {
            RangeCanonicalWire.lowercaseHex16($0.bitPattern)
        }.joined(separator: ",")
        if schemaID == Self.expectedGradeSchemaID, let colorGrade {
            canonical += "|grade=" + (try colorGrade.canonicalFingerprintComponent())
        }
        if schemaID == Self.expectedRawSchemaID {
            canonical += "|rawProjection=" + (rawProjection ?? "")
            canonical += "|authoredViewExposure=" +
                RangeCanonicalWire.lowercaseHex32(authoredViewExposure!.bitPattern)
            canonical += "|appliedCameraExposureStops=" +
                RangeCanonicalWire.lowercaseHex32(appliedCameraExposureStops!.bitPattern)
            canonical += "|exposurePolicy=" + (exposurePolicy ?? "")
            canonical += "|grade=" + (try colorGrade!.canonicalFingerprintComponent())
        }
        return RangeCanonicalWire.sha256Hex(Data(canonical.utf8))
    }

    /// Alias used by callers that prefer the fully-qualified source-stage
    /// name. The Codable field remains `colorGrade` for compact manifests.
    public var cameraSkyColorGrade: RangeSourceCameraSkyColorGrade? { colorGrade }
    public var grade: RangeSourceCameraSkyColorGrade? { colorGrade }

    private static func isSHA256(_ value: String) -> Bool {
        value.count == 64 && value.allSatisfy(\.isHexDigit)
    }
}

/// The small sibling-namespace receipt that binds the raw original EXR to
/// the DEBUG-only derived manifest. Courier hashes remain provenance pins,
/// while the app resource itself contains only this compact context and the
/// original EXR. It is intentionally separate from the sealed Native29
/// diagnostic package; the parent package remains immutable.
public struct RangeSourceCameraSkyRawContext: Codable, Equatable, Sendable {
    public static let schema = "native29.source-camera-sky.raw-context.v1"
    public static let namespace = "Native29SourceCameraSky"
    public static let contextFilename = "Native29SourceCameraSky.json"
    public static let sourceFilename = "kloppenheim_03_puresky_2k.exr"
    public static let expectedContextBytes = 1854
    public static let expectedContextSHA256 =
        "405af996e71fe1a545db496b11eaebc1d35142a3975f79e4af0230f4a3a65f77"
    public static let expectedSourceEXRBytes = 19_658_210
    public static let expectedSourceEXRSHA256 =
        "ded1d56d1f7a7462cced247f53a193b8e4f995d4e53f9f734addcd58cad42eee"
    public static let expectedSourceImageName = "Kloppenheim03_PureSky_2K"
    public static let expectedMappingMetadataSHA256 =
        "52139fa0eaea0742a5a2e122ee2636ca5def340348a71b28cdd98662688aa525"
    public static let expectedTerminalReceiptSHA256 =
        "1d2764fb05942eee7f2fe685a6b6a03ec0332ad658ca3492f181e1951e37f05d"
    public static let expectedWorkerDiagnosticsSHA256 =
        "1a3a1425fe16d325ef6de70b9099f9e2985ac0fe70a2e512803f78f46c96b819"
    public static let expectedDecodedBytes: Int64 = 234_881_024

    public let schema: String
    public let resourceID: String
    public let sourceEXRRelativePath: String
    public let sourceEXRBytes: Int
    public let sourceEXRSHA256: String
    public let sourceImageName: String
    public let mappingMetadataSHA256: String
    public let terminalReceiptSHA256: String
    public let workerDiagnosticsSHA256: String
    public let estimatedDecodedBytes: Int64
    public let program: RangeBakedSourceCameraSkyProgram

    public init(schema: String = Self.schema,
                resourceID: String,
                sourceEXRRelativePath: String = Self.sourceFilename,
                sourceEXRBytes: Int,
                sourceEXRSHA256: String,
                sourceImageName: String,
                mappingMetadataSHA256: String,
                terminalReceiptSHA256: String,
                workerDiagnosticsSHA256: String,
                estimatedDecodedBytes: Int64,
                program: RangeBakedSourceCameraSkyProgram) {
        self.schema = schema
        self.resourceID = resourceID
        self.sourceEXRRelativePath = sourceEXRRelativePath
        self.sourceEXRBytes = sourceEXRBytes
        self.sourceEXRSHA256 = sourceEXRSHA256
        self.sourceImageName = sourceImageName
        self.mappingMetadataSHA256 = mappingMetadataSHA256
        self.terminalReceiptSHA256 = terminalReceiptSHA256
        self.workerDiagnosticsSHA256 = workerDiagnosticsSHA256
        self.estimatedDecodedBytes = estimatedDecodedBytes
        self.program = program
    }

    private func readAuthenticatedSourceData(root: URL) throws -> Data {
        guard schema == Self.schema,
              resourceID == RangeBakedSourceCameraSkyProgram.expectedRawResourceID,
              resourceID == program.cameraSkyResourceID,
              sourceEXRRelativePath == Self.sourceFilename,
              sourceEXRBytes == Self.expectedSourceEXRBytes,
              sourceEXRSHA256.caseInsensitiveCompare(Self.expectedSourceEXRSHA256) == .orderedSame,
              sourceImageName == Self.expectedSourceImageName,
              mappingMetadataSHA256.caseInsensitiveCompare(Self.expectedMappingMetadataSHA256) == .orderedSame,
              terminalReceiptSHA256.caseInsensitiveCompare(Self.expectedTerminalReceiptSHA256) == .orderedSame,
              workerDiagnosticsSHA256.caseInsensitiveCompare(Self.expectedWorkerDiagnosticsSHA256) == .orderedSame,
              estimatedDecodedBytes == Self.expectedDecodedBytes,
              program.appliedCameraExposureStops?.bitPattern == Float(1).bitPattern else {
            throw RangeSourceCameraSkyError.invalid("raw-context-fields")
        }
        try program.validate(expectedResourceID: resourceID,
                             expectedResourceSHA256: sourceEXRSHA256,
                             actualWidth: RangeBakedSourceCameraSkyProgram.expectedRawWidth,
                             actualHeight: RangeBakedSourceCameraSkyProgram.expectedRawHeight)
        return try Self.readAuthenticatedFile(root: root,
                                              relativePath: sourceEXRRelativePath,
                                              expectedBytes: sourceEXRBytes,
                                              expectedSHA256: sourceEXRSHA256)
    }

    public func validate(root: URL) throws {
        _ = try readAuthenticatedSourceData(root: root)
    }

    /// Returns the exact source bytes authenticated by this compact context.
    /// Callers that need a second derived operation (for example the EXR
    /// header-only cost floor) must retain this bounded buffer rather than
    /// hash-then-reopen the sibling file through a package-relative URL.
    public func authenticatedSourceData(root: URL) throws -> Data {
        try readAuthenticatedSourceData(root: root)
    }

    private static func readAuthenticatedFile(root: URL,
                                              relativePath: String,
                                              expectedBytes: Int,
                                              expectedSHA256: String) throws -> Data {
        let root = root.standardizedFileURL
        var rootIsDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &rootIsDirectory),
              rootIsDirectory.boolValue,
              root.path == root.resolvingSymlinksInPath().standardizedFileURL.path,
              relativePath.first != "/",
              !relativePath.contains("..") else {
            throw RangeSourceCameraSkyError.invalid("raw-context-root")
        }
        let url = root.appendingPathComponent(relativePath).standardizedFileURL
        guard url.path.hasPrefix(root.path + "/"),
              FileManager.default.fileExists(atPath: url.path),
              url.path == url.resolvingSymlinksInPath().standardizedFileURL.path else {
            throw RangeSourceCameraSkyError.invalid("raw-context-path")
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            throw RangeSourceCameraSkyError.invalid("raw-context-not-file")
        }
        let attributes = try url.resourceValues(forKeys: [.isRegularFileKey,
                                                           .isSymbolicLinkKey,
                                                           .fileSizeKey])
        guard attributes.isRegularFile == true,
              attributes.isSymbolicLink != true,
              attributes.fileSize == expectedBytes else {
            throw RangeSourceCameraSkyError.invalid("raw-context-file-size")
        }
        let data = try Data(contentsOf: url, options: [.mappedIfSafe])
        guard data.count == expectedBytes,
              RangeCanonicalWire.sha256Hex(data).caseInsensitiveCompare(expectedSHA256) == .orderedSame else {
            throw RangeSourceCameraSkyError.invalid("raw-context-sha")
        }
        return data
    }

    public static func load(root: URL) throws -> Self {
        let data = try readAuthenticatedFile(root: root,
                                             relativePath: contextFilename,
                                             expectedBytes: expectedContextBytes,
                                             expectedSHA256: expectedContextSHA256)
        let value = try JSONDecoder().decode(Self.self, from: data)
        try value.validate(root: root)
        return value
    }

    public static func loadAuthenticated(root: URL) throws -> RangeAuthenticatedRawCameraSkyBinding {
        let contextData = try readAuthenticatedFile(root: root,
                                                     relativePath: contextFilename,
                                                     expectedBytes: expectedContextBytes,
                                                     expectedSHA256: expectedContextSHA256)
        let context = try JSONDecoder().decode(Self.self, from: contextData)
        let sourceData = try context.authenticatedSourceData(root: root)
        return try RangeAuthenticatedRawCameraSkyBinding(
            context: context,
            root: root.standardizedFileURL,
            sourceURL: root.appendingPathComponent(context.sourceEXRRelativePath).standardizedFileURL,
            sourceData: sourceData)
    }

    public static func loadOffMain(rootPath: String) async -> Result<Self, Error> {
        let worker = Task.detached(priority: .userInitiated) {
            () -> Result<Self, Error> in
            do {
                try Task.checkCancellation()
                let value = try load(root: URL(fileURLWithPath: rootPath, isDirectory: true))
                try Task.checkCancellation()
                return .success(value)
            } catch {
                return .failure(error)
            }
        }
        return await withTaskCancellationHandler(operation: { await worker.value },
                                                 onCancel: { worker.cancel() })
    }

    public static func loadAuthenticatedOffMain(rootPath: String) async -> Result<RangeAuthenticatedRawCameraSkyBinding, Error> {
        let worker = Task.detached(priority: .userInitiated) {
            () -> Result<RangeAuthenticatedRawCameraSkyBinding, Error> in
            do {
                try Task.checkCancellation()
                let value = try loadAuthenticated(root: URL(fileURLWithPath: rootPath, isDirectory: true))
                try Task.checkCancellation()
                return .success(value)
            } catch {
                return .failure(error)
            }
        }
        return await withTaskCancellationHandler(operation: { await worker.value },
                                                 onCancel: { worker.cancel() })
    }

    public func sourceURL(root: URL) throws -> URL {
        try validate(root: root)
        return root.appendingPathComponent(sourceEXRRelativePath)
    }
}

/// A raw camera-sky source authenticated once at the sibling bundle boundary.
/// The same typed binding is consumed by the loader and EXR logical-cost
/// preparation; neither is allowed to reinterpret the raw path as package
/// relative or reopen it through a different URL.
public struct RangeAuthenticatedRawCameraSkyBinding: @unchecked Sendable, Equatable {
    public let context: RangeSourceCameraSkyRawContext
    public let root: URL
    public let sourceURL: URL
    public let sourceData: Data

    public init(context: RangeSourceCameraSkyRawContext,
                root: URL,
                sourceURL: URL,
                sourceData: Data) throws {
        let canonicalRoot = root.standardizedFileURL
        let canonicalSource = sourceURL.standardizedFileURL
        guard canonicalRoot.path == canonicalRoot.resolvingSymlinksInPath().standardizedFileURL.path,
              canonicalSource == canonicalRoot.appendingPathComponent(context.sourceEXRRelativePath)
                  .standardizedFileURL,
              sourceData.count == context.sourceEXRBytes,
              RangeCanonicalWire.sha256Hex(sourceData)
                  .caseInsensitiveCompare(context.sourceEXRSHA256) == .orderedSame else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-authentication")
        }
        self.context = context
        self.root = canonicalRoot
        self.sourceURL = canonicalSource
        self.sourceData = sourceData
    }

    /// Validates the full manifest/permit/package boundary used by both the
    /// loader and cost preparation. The permit is intentionally optional for
    /// source-compatible callers, but a diagnostic raw binding cannot be
    /// accepted without one.
    public func validate(resource: RangeBakedResource,
                         lighting: RangeBakedLightingContract?,
                         packageRoot: URL,
                         diagnosticPermit: Native29DiagnosticPermit?) throws {
        let package = packageRoot.standardizedFileURL
        let expectedRoot = package.deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(RangeSourceCameraSkyRawContext.namespace)
            .standardizedFileURL
        guard diagnosticPermit != nil else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-permit")
        }
        guard diagnosticPermit?.admits(resource: resource) == true else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-permit-resource")
        }
        guard self.root.path == expectedRoot.path else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-root")
        }
        guard resource.id == RangeBakedSourceCameraSkyProgram.expectedRawResourceID else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-resource-id")
        }
        guard resource.kind == .environment else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-resource-kind")
        }
        guard resource.path == "\(RangeSourceCameraSkyRawContext.namespace)/\(RangeSourceCameraSkyRawContext.sourceFilename)" else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-resource-path")
        }
        guard resource.sha256.caseInsensitiveCompare(context.sourceEXRSHA256) == .orderedSame else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-resource-sha")
        }
        guard resource.width == context.program.width,
              resource.height == context.program.height else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-resource-dimensions")
        }
        guard resource.estimatedDecodedBytes == context.estimatedDecodedBytes else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-resource-estimate")
        }
        guard lighting?.cameraSkyResourceID == resource.id else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-lighting-camera")
        }
        guard lighting?.environmentResourceID != resource.id else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-lighting-environment")
        }
        guard lighting?.sourceCameraSkyProgram == context.program else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-lighting-program")
        }
        guard context.program.cameraSkyResourceSHA256.caseInsensitiveCompare(resource.sha256) == .orderedSame else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-program-sha")
        }
        try context.program.validate(expectedResourceID: resource.id,
                                     expectedResourceSHA256: resource.sha256,
                                     actualWidth: resource.width,
                                     actualHeight: resource.height)
        let expectedSourceURL = root.appendingPathComponent(RangeSourceCameraSkyRawContext.sourceFilename)
            .standardizedFileURL
        guard sourceURL.path == expectedSourceURL.path else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-source-url")
        }
        guard sourceData.count == context.sourceEXRBytes,
              RangeCanonicalWire.sha256Hex(sourceData)
                  .caseInsensitiveCompare(context.sourceEXRSHA256) == .orderedSame else {
            throw RangeSourceCameraSkyError.invalid("raw-binding-source-bytes")
        }
    }
}

/// Resolves the source color authority for an authenticated environment.
///
/// The ordinary environment path is header-authoritative: only the two
/// supported OpenEXR interop IDs are accepted and an absent/unknown ID fails
/// closed.  The retained raw Blender camera-sky source is the one deliberate
/// exception.  Its exact source bytes and scene-linear Rec.709 interpretation
/// are already bound by the typed program/context and DEBUG permit, so an
/// absent header can use that proof.  A present display/unknown header is a
/// conflict with that recipe and is never silently overridden.
public enum RangeEnvironmentColorInteropResolver {
    public static func sourceColorSpace(
        resource: RangeBakedResource,
        metadata: RangeOpenEXRMetadata,
        decoded: RangeOpenEXRDecodedImage,
        lighting: RangeBakedLightingContract?,
        packageRoot: URL,
        rawCameraSkyBinding: RangeAuthenticatedRawCameraSkyBinding?,
        diagnosticPermit: Native29DiagnosticPermit?
    ) throws -> String {
        let isTypedRawCameraSky = lighting?.cameraSkyResourceID == resource.id &&
            lighting?.sourceCameraSkyProgram?.schemaID == RangeBakedSourceCameraSkyProgram.expectedRawSchemaID

        if isTypedRawCameraSky {
            guard let rawCameraSkyBinding else {
                throw RangeSourceCameraSkyError.invalid("raw-color-interop-binding")
            }
            do {
                try rawCameraSkyBinding.validate(resource: resource,
                                                 lighting: lighting,
                                                 packageRoot: packageRoot,
                                                 diagnosticPermit: diagnosticPermit)
            } catch {
                throw RangeSourceCameraSkyError.invalid(
                    "raw-color-interop-binding:" + String(describing: error))
            }
            guard metadata.width == rawCameraSkyBinding.context.program.width,
                  metadata.height == rawCameraSkyBinding.context.program.height,
                  metadata.dataWindowMinX == 0,
                  metadata.dataWindowMinY == 0,
                  metadata.pixelBytes == RangeOpenEXRRuntime.floatPixelBytes,
                  metadata.channelKind == RangeOpenEXRRuntime.rgbaChannelKind,
                  decoded.width == metadata.width,
                  decoded.height == metadata.height,
                  decoded.dataWindowMinX == metadata.dataWindowMinX,
                  decoded.dataWindowMinY == metadata.dataWindowMinY,
                  decoded.pixelBytes == metadata.pixelBytes,
                  decoded.channelKind == metadata.channelKind,
                  decoded.compression == metadata.compression else {
                throw RangeSourceCameraSkyError.invalid("raw-color-interop-layout")
            }
            switch metadata.colorInteropID {
            case nil:
                return "linear-srgb"
            case "lin_rec709_scene":
                return "linear-srgb"
            default:
                let interop = metadata.colorInteropID ?? "absent"
                throw RangeSourceCameraSkyError.invalid(
                    "raw-color-interop-conflict:" + interop)
            }
        }

        switch metadata.colorInteropID {
        case "lin_rec709_scene": return "linear-srgb"
        case "srgb_rec709_display": return "srgb"
        default:
            let interop = metadata.colorInteropID ?? "absent"
            throw RangeOpenEXRRuntimeError.unsupportedOrInvalid(
                "environment-unsupported-color-interop:" + interop)
        }
    }
}

/// Creates the only permitted manifest overlay for the raw camera sky. The
/// source, geometry, materials, profiles, cells, and physics fields are
/// copied untouched; only the existing `source.sky` row and its typed camera
/// lighting binding are replaced.
public enum RangeSourceCameraSkyRawManifest {
    public static func derivedManifest(from manifest: RangeBakedAssetManifest,
                                       program: RangeBakedSourceCameraSkyProgram,
                                       sourcePath: String,
                                       estimatedDecodedBytes: Int64) throws -> RangeBakedAssetManifest {
        guard program.schemaID == RangeBakedSourceCameraSkyProgram.expectedRawSchemaID,
              sourcePath == "\(RangeSourceCameraSkyRawContext.namespace)/\(RangeSourceCameraSkyRawContext.sourceFilename)",
              let index = manifest.resources.firstIndex(where: { $0.id == program.cameraSkyResourceID }),
              manifest.resources[index].kind == .environment,
              estimatedDecodedBytes == 234_881_024 else {
            throw RangeSourceCameraSkyError.invalid("raw-manifest-resource")
        }
        try program.validate()
        let old = manifest.resources[index]
        let updated = RangeBakedResource(
            id: old.id, kind: old.kind, path: sourcePath,
            sha256: program.cameraSkyResourceSHA256,
            dependencies: old.dependencies, residencyGroup: old.residencyGroup,
            estimatedDecodedBytes: estimatedDecodedBytes,
            triangleCount: old.triangleCount, submissionCount: old.submissionCount,
            width: program.width, height: program.height, mipLevels: old.mipLevels,
            uvScale: old.uvScale, colorSpace: old.colorSpace, semantic: old.semantic,
            channels: old.channels, format: old.format, textureDecode: old.textureDecode,
            suppliedTextureMips: old.suppliedTextureMips,
            sourceRampWeightMips: old.sourceRampWeightMips,
            scalarField: old.scalarField, turfSpatial: old.turfSpatial,
            turfOperationFields: old.turfOperationFields, auxiliaryUV0: old.auxiliaryUV0,
            roofFrame: old.roofFrame, uvNames: old.uvNames,
            attributeContract: old.attributeContract)
        var resources = manifest.resources
        resources[index] = updated
        guard let lighting = manifest.lighting else {
            throw RangeSourceCameraSkyError.invalid("raw-manifest-lighting")
        }
        let updatedLighting = RangeBakedLightingContract(
            environmentResourceID: lighting.environmentResourceID,
            cameraSkyResourceID: program.cameraSkyResourceID,
            rotationEulerRadians: lighting.rotationEulerRadians,
            intensityExponent: lighting.intensityExponent,
            exposure: lighting.exposure,
            sunDirectionRealityKit: lighting.sunDirectionRealityKit,
            sunColorLinear: lighting.sunColorLinear,
            sunIntensity: lighting.sunIntensity,
            twinSun: lighting.twinSun,
            sunAngularDiameterDegrees: lighting.sunAngularDiameterDegrees,
            sourceWorldIlluminationProgram: lighting.sourceWorldIlluminationProgram,
            sourceCameraSkyProgram: program)
        return RangeBakedAssetManifest(
            schemaVersion: manifest.schemaVersion, sceneID: manifest.sceneID,
            source: manifest.source, nativeToOPSCalibration: manifest.nativeToOPSCalibration,
            visualCoordinateSystem: manifest.visualCoordinateSystem,
            metersPerUnit: manifest.metersPerUnit,
            axisTransformApplied: manifest.axisTransformApplied,
            resources: resources, materials: manifest.materials,
            prototypes: manifest.prototypes, cells: manifest.cells,
            globalCellIDs: manifest.globalCellIDs, profiles: manifest.profiles,
            cameraPresets: manifest.cameraPresets, anchorsOPS: manifest.anchorsOPS,
            physicsScenePath: manifest.physicsScenePath, attribution: manifest.attribution,
            lighting: updatedLighting,
            roleScopedShadowSelection: manifest.roleScopedShadowSelection,
            wholeCandidateReconciliationV28: manifest.wholeCandidateReconciliationV28)
    }
}

public enum RangeSourceCameraSkyError: Error, Equatable, Sendable {
    case invalid(String)
}

/// Identity used by the visible camera-sky presentation cache. Legacy
/// resources retain their historical `id:sha` key byte-for-byte; an opt-in
/// basis program adds its validated fingerprint so a changed sampler recipe
/// cannot leave an old EnvironmentResource installed.
public enum RangeSourceCameraSkyPresentationIdentity {
    public static func signature(resourceID: String,
                                 resourceSHA256: String,
                                 program: RangeBakedSourceCameraSkyProgram?) throws -> String {
        guard !resourceID.isEmpty,
              resourceSHA256.count == 64,
              resourceSHA256.allSatisfy(\.isHexDigit) else {
            throw RangeSourceCameraSkyError.invalid("presentation-resource-pin")
        }
        let legacy = "\(resourceID):\(resourceSHA256)"
        guard let program else { return legacy }
        try program.validate(expectedResourceID: resourceID,
                             expectedResourceSHA256: resourceSHA256)
        return "\(legacy):program=\(try program.fingerprint())"
    }
}

/// Pure presentation state used by the ARView owner. A missing incoming
/// signature means that the optional camera sky is unavailable and the owner
/// must restore the background it captured before its first installation.
public enum RangeSourceCameraSkyPresentationTransition: Equatable, Sendable {
    case unchanged
    case install(signature: String)
    case replace(signature: String)
    case restore

    public static func action(currentSignature: String?,
                              incomingSignature: String?) -> Self {
        switch (currentSignature, incomingSignature) {
        case (nil, nil): return .unchanged
        case (nil, let signature?): return .install(signature: signature)
        case (let current?, nil):
            _ = current
            return .restore
        case (let current?, let incoming?):
            return current == incoming ? .unchanged : .replace(signature: incoming)
        }
    }
}

private enum RangeSourceCameraSkyBasisMath {
    static func validate(_ matrix: [Double], name: String) throws {
        guard matrix.count == 9, matrix.allSatisfy(\.isFinite) else {
            throw RangeSourceCameraSkyError.invalid("\(name)-matrix")
        }
        let columns = (0..<3).map { column in
            Vector3D(matrix[column * 3], matrix[column * 3 + 1], matrix[column * 3 + 2])
        }
        guard columns.allSatisfy({ abs($0.magnitude - 1) <= 1e-9 }),
              abs(columns[0].dot(columns[1])) <= 1e-9,
              abs(columns[0].dot(columns[2])) <= 1e-9,
              abs(columns[1].dot(columns[2])) <= 1e-9,
              abs(columns[0].cross(columns[1]).dot(columns[2]) - 1) <= 1e-9 else {
            throw RangeSourceCameraSkyError.invalid("\(name)-orthonormal")
        }
    }

    static func multiply(_ matrix: [Double], _ value: Vector3D) throws -> Vector3D {
        try validate(matrix, name: "matrix")
        let result = Vector3D(
            matrix[0] * value.x + matrix[3] * value.y + matrix[6] * value.z,
            matrix[1] * value.x + matrix[4] * value.y + matrix[7] * value.z,
            matrix[2] * value.x + matrix[5] * value.y + matrix[8] * value.z)
        guard result.isFinite else { throw RangeSourceCameraSkyError.invalid("matrix-result") }
        return result
    }

    static func multiplyInverse(_ matrix: [Double], _ value: Vector3D) throws -> Vector3D {
        try validate(matrix, name: "matrix")
        // The validated bases are proper orthonormal matrices, so inverse is
        // the transpose. Keep this explicit to avoid an unbounded generic
        // matrix implementation in the runtime support target.
        let transposed = [matrix[0], matrix[3], matrix[6],
                          matrix[1], matrix[4], matrix[7],
                          matrix[2], matrix[5], matrix[8]]
        return try multiply(transposed, value)
    }
}

/// Float pixels in the authenticated top-origin source-image convention.
/// `rgba` is scene-linear Rec.709 and contains exactly width*height*4 words.
public struct RangeSourceCameraSkyRGBAImage: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let rgba: [Float]

    public init(width: Int, height: Int, rgba: [Float]) throws {
        guard width > 1, height > 1, width <= 16384, height <= 8192 else {
            throw RangeSourceCameraSkyError.invalid("rgba-image-dimensions")
        }
        let expectedWidth = height.multipliedReportingOverflow(by: 2)
        let pixelCount = width.multipliedReportingOverflow(by: height)
        let wordCount = pixelCount.overflow
            ? (partialValue: 0, overflow: true)
            : pixelCount.partialValue.multipliedReportingOverflow(by: 4)
        guard width > 1, height > 1, !expectedWidth.overflow,
              width == expectedWidth.partialValue,
              !pixelCount.overflow, !wordCount.overflow,
              rgba.count == wordCount.partialValue,
              rgba.allSatisfy(\.isFinite) else {
            throw RangeSourceCameraSkyError.invalid("rgba-image")
        }
        self.width = width
        self.height = height
        self.rgba = rgba
    }

    public func sample(direction: Vector3D,
                       program: RangeBakedSourceCameraSkyProgram) throws -> SIMD4<Float> {
        let context = try RangeSourceCameraSkySamplerContext(program: program)
        return try sample(direction: direction, context: context)
    }

    fileprivate func sample(direction: Vector3D,
                            context: RangeSourceCameraSkySamplerContext) throws -> SIMD4<Float> {
        guard width == context.program.width, height == context.program.height else {
            throw RangeSourceCameraSkyError.invalid("image-dimensions")
        }
        let rawUV = try context.rawEnvironmentUV(fromNativeDirection: direction)
        let u: Double
        let v: Double
        if let rawUV {
            u = Double(rawUV.0)
            v = Double(rawUV.1)
        } else {
            let p = try context.processedDirection(fromNativeDirection: direction)
            let pi = Double.pi
            u = 0.5 - atan2(p.y, p.x) / (2 * pi)
            v = 0.5 + atan2(p.z, hypot(p.x, p.y)) / pi
        }
        let wrappedU = u - floor(u)
        let clampedV = min(1, max(0, v))
        let x = wrappedU * Double(width) - 0.5
        let y = (1 - clampedV) * Double(height) - 0.5
        let x0 = Int(floor(x)), y0 = Int(floor(y))
        let fx = Float(x - Double(x0)), fy = Float(y - Double(y0))
        let x1 = x0 + 1
        let y1 = y0 + 1
        let p00 = pixel(x: wrap(x0, width), y: clamp(y0, height))
        let p10 = pixel(x: wrap(x1, width), y: clamp(y0, height))
        let p01 = pixel(x: wrap(x0, width), y: clamp(y1, height))
        let p11 = pixel(x: wrap(x1, width), y: clamp(y1, height))
        let top = p00 + (p10 - p00) * fx
        let bottom = p01 + (p11 - p01) * fx
        let bilinear = top + (bottom - top) * fy
        // The captured shader is pointwise over the sampled source color:
        // bilinear source interpolation happens first, then the nonlinear
        // HueSat/Gamma/MIX/strength grade is evaluated once.
        let graded = context.program.colorGrade?.applyingUnchecked(to: bilinear) ?? bilinear
        guard let stops = context.program.appliedCameraExposureStops else {
            return graded
        }
        let multiplier = powf(2, stops)
        guard multiplier.isFinite else {
            throw RangeSourceCameraSkyError.invalid("raw-exposure")
        }
        return SIMD4(graded.x * multiplier, graded.y * multiplier,
                     graded.z * multiplier, graded.w)
    }

    private func pixel(x: Int, y: Int) -> SIMD4<Float> {
        let offset = (y * width + x) * 4
        return SIMD4(rgba[offset], rgba[offset + 1], rgba[offset + 2], rgba[offset + 3])
    }

    private func wrap(_ value: Int, _ limit: Int) -> Int {
        let remainder = value % limit
        return remainder >= 0 ? remainder : remainder + limit
    }

    private func clamp(_ value: Int, _ limit: Int) -> Int {
        min(limit - 1, max(0, value))
    }
}

public struct RangeSourceCameraSkyCubeFace: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let rgba: [Float]

    public init(width: Int, height: Int, rgba: [Float]) throws {
        guard width > 0, width <= 4096, height > 0, height <= 4096 else {
            throw RangeSourceCameraSkyError.invalid("cube-face-dimensions")
        }
        let pixelCount = width.multipliedReportingOverflow(by: height)
        let wordCount = pixelCount.overflow
            ? (partialValue: 0, overflow: true)
            : pixelCount.partialValue.multipliedReportingOverflow(by: 4)
        guard width > 0, width == height,
              !pixelCount.overflow, !wordCount.overflow,
              rgba.count == wordCount.partialValue,
              rgba.allSatisfy(\.isFinite) else {
            throw RangeSourceCameraSkyError.invalid("cube-face")
        }
        self.width = width
        self.height = height
        self.rgba = rgba
    }

#if canImport(CoreGraphics)
    /// Creates the exact 32-bit floating-point CGImage consumed by the
    /// iOS18 TextureResource.cube API. The bytes are generated in-memory;
    /// no derivative image is emitted to the package or filesystem.
    public func makeCGImage() throws -> CGImage {
        let byteCount = rgba.count.multipliedReportingOverflow(by: MemoryLayout<Float>.size)
        let rowBytes = width.multipliedReportingOverflow(by: 4 * MemoryLayout<Float>.size)
        guard !byteCount.overflow, !rowBytes.overflow else {
            throw RangeSourceCameraSkyError.invalid("cube-face-provider-budget")
        }
        var data = Data(capacity: byteCount.partialValue)
        rgba.withUnsafeBytes { data.append(contentsOf: $0) }
        guard let provider = CGDataProvider(data: data as CFData),
              let colorSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else {
            throw RangeSourceCameraSkyError.invalid("cube-face-provider")
        }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
            .union(.floatComponents)
            .union(.byteOrder32Little)
        guard let image = CGImage(width: width, height: height,
                                  bitsPerComponent: 32, bitsPerPixel: 128,
                                  bytesPerRow: rowBytes.partialValue, space: colorSpace,
                                  bitmapInfo: bitmapInfo, provider: provider,
                                  decode: nil, shouldInterpolate: false,
                                  intent: .defaultIntent) else {
            throw RangeSourceCameraSkyError.invalid("cube-face-image")
        }
        return image
    }
#endif
}

/// Memory accounting for the CPU and minimum generated representation. This
/// is deliberately separate from undocumented SDK/provider/mipmap overhead;
/// callers must keep those unknowns explicit rather than treating this as a
/// hard phone-memory ceiling.
public struct RangeSourceCameraSkyMemoryEstimate: Equatable, Sendable {
    public let sourceBytes: Int
    public let faceFloatBytes: Int
    public let providerBytes: Int
    public let cpuTransientBytes: Int
    public let gpuInputBytes: Int
    public let gpuSpecularBytes: Int
    public let minimumGeneratedBytes: Int
}

public enum RangeSourceCameraSkyCubeFactory {
    /// Includes decoded source, all six float faces, and six CGDataProvider
    /// copies that coexist while TextureResource.cube consumes them.
    public static let maximumCPUTransientBytes = 512 * 1024 * 1024
    /// A conservative logical charge for the cube input plus a 4/3 mip-chain
    /// estimate. RealityKit's internal/prefilter overhead remains unknown.
    public static let maximumGeneratedRepresentationBytes = 1536 * 1024 * 1024

    public static func memoryEstimate(faceSize: Int) throws -> RangeSourceCameraSkyMemoryEstimate {
        guard faceSize > 1, faceSize <= 8192 else {
            throw RangeSourceCameraSkyError.invalid("cube-memory-dimensions")
        }
        let sourceWidth = faceSize.multipliedReportingOverflow(by: 2)
        let sourcePixels = sourceWidth.overflow
            ? (partialValue: 0, overflow: true)
            : sourceWidth.partialValue.multipliedReportingOverflow(by: faceSize)
        let wordsPerImage = sourcePixels.overflow
            ? (partialValue: 0, overflow: true)
            : sourcePixels.partialValue.multipliedReportingOverflow(by: 4)
        let sourceBytes = wordsPerImage.overflow
            ? (partialValue: 0, overflow: true)
            : wordsPerImage.partialValue.multipliedReportingOverflow(by: MemoryLayout<Float>.size)
        let facePixels = faceSize.multipliedReportingOverflow(by: faceSize)
        let faceWords = facePixels.overflow
            ? (partialValue: 0, overflow: true)
            : facePixels.partialValue.multipliedReportingOverflow(by: 4 * 6)
        let faceBytes = faceWords.overflow
            ? (partialValue: 0, overflow: true)
            : faceWords.partialValue.multipliedReportingOverflow(by: MemoryLayout<Float>.size)
        guard !sourceBytes.overflow, !faceBytes.overflow else {
            throw RangeSourceCameraSkyError.invalid("cube-memory-overflow")
        }
        let cpuWithoutProviders = sourceBytes.partialValue.addingReportingOverflow(faceBytes.partialValue)
        let providerBytes = faceBytes
        let cpuTransient = !cpuWithoutProviders.overflow && !providerBytes.overflow
            ? cpuWithoutProviders.partialValue.addingReportingOverflow(providerBytes.partialValue)
            : (partialValue: 0, overflow: true)
        let gpuSpecularProduct = !faceBytes.overflow
            ? faceBytes.partialValue.multipliedReportingOverflow(by: 4)
            : (partialValue: 0, overflow: true)
        let gpuSpecular = !gpuSpecularProduct.overflow
            ? gpuSpecularProduct.partialValue / 3
            : 0
        let generated = !gpuSpecularProduct.overflow
            ? faceBytes.partialValue.addingReportingOverflow(gpuSpecular)
            : (partialValue: 0, overflow: true)
        guard !cpuTransient.overflow, !gpuSpecularProduct.overflow, !generated.overflow,
              cpuTransient.partialValue <= maximumCPUTransientBytes,
              generated.partialValue <= maximumGeneratedRepresentationBytes else {
            throw RangeSourceCameraSkyError.invalid("cube-memory-budget")
        }
        return RangeSourceCameraSkyMemoryEstimate(
            sourceBytes: sourceBytes.partialValue,
            faceFloatBytes: faceBytes.partialValue,
            providerBytes: providerBytes.partialValue,
            cpuTransientBytes: cpuTransient.partialValue,
            gpuInputBytes: faceBytes.partialValue,
            gpuSpecularBytes: gpuSpecular,
            minimumGeneratedBytes: generated.partialValue)
    }

    /// Convert a decoded source image to the canonical top-origin float
    /// buffer. CGImage provider rows are copied without a UIKit/UI-coordinate
    /// transform; the focused synthetic test pins this row convention.
#if canImport(CoreGraphics)
    public static func makeSourceImage(from image: CGImage) throws -> RangeSourceCameraSkyRGBAImage {
        let width = image.width
        let height = image.height
        guard width > 1, height > 1, width <= 16384, height <= 8192 else {
            throw RangeSourceCameraSkyError.invalid("source-image-dimensions")
        }
        let expectedWidth = height.multipliedReportingOverflow(by: 2)
        let pixelCount = width.multipliedReportingOverflow(by: height)
        let wordCount = pixelCount.overflow
            ? (partialValue: 0, overflow: true)
            : pixelCount.partialValue.multipliedReportingOverflow(by: 4)
        let sourceBytes = wordCount.overflow
            ? (partialValue: 0, overflow: true)
            : wordCount.partialValue.multipliedReportingOverflow(by: MemoryLayout<Float>.size)
        guard !expectedWidth.overflow, width == expectedWidth.partialValue,
              !pixelCount.overflow, !wordCount.overflow,
              !sourceBytes.overflow,
              sourceBytes.partialValue <= maximumCPUTransientBytes else {
            throw RangeSourceCameraSkyError.invalid("source-image-dimensions")
        }
        var rgba = [Float](repeating: 0, count: wordCount.partialValue)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) else {
            throw RangeSourceCameraSkyError.invalid("source-image-colorspace")
        }
        let didDraw = rgba.withUnsafeMutableBytes { rawBuffer -> Bool in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(data: baseAddress, width: width, height: height,
                                           bitsPerComponent: 32, bytesPerRow: width * 16,
                                           space: colorSpace,
                                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                                               | CGBitmapInfo.floatComponents.rawValue
                                               | CGBitmapInfo.byteOrder32Little.rawValue) else {
                return false
            }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard didDraw else {
            throw RangeSourceCameraSkyError.invalid("source-image-context")
        }
        return try RangeSourceCameraSkyRGBAImage(width: width, height: height, rgba: rgba)
    }

#if canImport(ImageIO)
    /// Decode and canonicalize on the caller's worker task. The returned
    /// value is Sendable and contains no CGImage/provider lifetime.
    public static func makeSourceImage(contentsOf url: URL) throws -> RangeSourceCameraSkyRGBAImage {
        let options = [kCGImageSourceShouldAllowFloat: true] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, options) else {
            throw RangeSourceCameraSkyError.invalid("source-image-decode")
        }
        return try makeSourceImage(from: image)
    }
#endif
#endif

    /// Produce full input-derived cube faces. For a 2:1 panorama, each cube
    /// face uses the input height (the source's full vertical sampling), not
    /// a width/4 downsample. This preserves source quality without emitting a
    /// derivative file; memory is bounded before allocation below.
    public static func makeCubeFaces(from image: RangeSourceCameraSkyRGBAImage,
                                     program: RangeBakedSourceCameraSkyProgram) throws -> [RangeSourceCameraSkyCubeFace] {
        let context = try RangeSourceCameraSkySamplerContext(program: program)
        guard image.width == program.width, image.height == program.height else {
            throw RangeSourceCameraSkyError.invalid("cube-face-dimensions")
        }
        let faceSize = image.height
        let estimate = try memoryEstimate(faceSize: faceSize)
        let sourceBytes = image.rgba.count.multipliedReportingOverflow(by: MemoryLayout<Float>.size)
        let faceWords = faceSize.multipliedReportingOverflow(by: faceSize)
        let faceBytes: (partialValue: Int, overflow: Bool)
        if faceWords.overflow {
            faceBytes = (0, true)
        } else {
            faceBytes = faceWords.partialValue.multipliedReportingOverflow(by: 4 * 6 * MemoryLayout<Float>.size)
        }
        let totalBytes = sourceBytes.overflow || faceBytes.overflow
            ? (partialValue: 0, overflow: true)
            : sourceBytes.partialValue.addingReportingOverflow(faceBytes.partialValue)
        let providerInclusiveBytes = !totalBytes.overflow
            ? totalBytes.partialValue.addingReportingOverflow(estimate.providerBytes)
            : (partialValue: 0, overflow: true)
        guard !sourceBytes.overflow, !faceBytes.overflow, !totalBytes.overflow,
              !providerInclusiveBytes.overflow,
              providerInclusiveBytes.partialValue <= maximumCPUTransientBytes else {
            throw RangeSourceCameraSkyError.invalid("cube-memory-budget")
        }
        return try (0..<6).map { face in
            var rgba = [Float](repeating: 0, count: faceSize * faceSize * 4)
            for y in 0..<faceSize {
                try Task.checkCancellation()
                for x in 0..<faceSize {
                    let sx = (Double(x) + 0.5) / Double(faceSize) * 2 - 1
                    let sy = (Double(y) + 0.5) / Double(faceSize) * 2 - 1
                    let direction = cubeDirection(face: face, x: sx, y: sy)
                    let value = try image.sample(direction: direction, context: context)
                    let offset = (y * faceSize + x) * 4
                    rgba[offset] = value.x
                    rgba[offset + 1] = value.y
                    rgba[offset + 2] = value.z
                    rgba[offset + 3] = value.w
                }
            }
            return try RangeSourceCameraSkyCubeFace(width: faceSize, height: faceSize, rgba: rgba)
        }
    }

#if canImport(CoreGraphics)
    /// Provider conversion is intentionally performed by the caller's worker
    /// task, away from the main actor. The returned CGImages retain their
    /// providers independently of the face arrays.
    public static func makeCGImages(from faces: [RangeSourceCameraSkyCubeFace]) throws -> [CGImage] {
        guard !faces.isEmpty,
              let first = faces.first,
              faces.allSatisfy({ $0.width == first.width && $0.height == first.height }) else {
            throw RangeSourceCameraSkyError.invalid("cube-face-provider-shape")
        }
        let estimate = try memoryEstimate(faceSize: first.width)
        guard estimate.cpuTransientBytes <= maximumCPUTransientBytes else {
            throw RangeSourceCameraSkyError.invalid("cube-face-provider-budget")
        }
        var images: [CGImage] = []
        images.reserveCapacity(faces.count)
        for face in faces {
            try Task.checkCancellation()
            images.append(try face.makeCGImage())
        }
        try Task.checkCancellation()
        return images
    }
#endif

    // Internal for the focused transport test: it verifies the declared
    // source-to-cube convention without importing RealityKit or sampling a
    // native environment. The public API's face order is pinned separately.
    static func cubeDirection(face: Int, x: Double, y: Double) -> Vector3D {
        // Metal/RealityKit face order is [+X,-X,+Y,-Y,+Z,-Z]. This is the
        // standard right-handed cube orientation with image rows top-origin.
        switch face {
        case 0: return Vector3D(1, -y, -x)
        case 1: return Vector3D(-1, -y, x)
        case 2: return Vector3D(x, 1, y)
        case 3: return Vector3D(x, -1, -y)
        case 4: return Vector3D(x, -y, 1)
        default: return Vector3D(-x, -y, -1)
        }
    }
}

/// Immutable validated sampler state used by a full cube resample. Keeping
/// the named A/Q inverses here avoids revalidating both bases for every pixel
/// while preserving the explicit source-world composition.
fileprivate struct RangeSourceCameraSkySamplerContext: Sendable {
    let program: RangeBakedSourceCameraSkyProgram
    private let inverseQ: [Double]
    private let inverseA: [Double]

    init(program: RangeBakedSourceCameraSkyProgram) throws {
        try program.validate()
        self.program = program
        self.inverseQ = [program.sourceToNativeQColumnMajor[0],
                         program.sourceToNativeQColumnMajor[3],
                         program.sourceToNativeQColumnMajor[6],
                         program.sourceToNativeQColumnMajor[1],
                         program.sourceToNativeQColumnMajor[4],
                         program.sourceToNativeQColumnMajor[7],
                         program.sourceToNativeQColumnMajor[2],
                         program.sourceToNativeQColumnMajor[5],
                         program.sourceToNativeQColumnMajor[8]]
        self.inverseA = [program.cameraToSourceAColumnMajor[0],
                         program.cameraToSourceAColumnMajor[3],
                         program.cameraToSourceAColumnMajor[6],
                         program.cameraToSourceAColumnMajor[1],
                         program.cameraToSourceAColumnMajor[4],
                         program.cameraToSourceAColumnMajor[7],
                         program.cameraToSourceAColumnMajor[2],
                         program.cameraToSourceAColumnMajor[5],
                         program.cameraToSourceAColumnMajor[8]]
    }

    func processedDirection(fromNativeDirection native: Vector3D) throws -> Vector3D {
        guard native.isFinite, native.magnitude > 1e-12,
              let normalized = native.normalized() else {
            throw RangeSourceCameraSkyError.invalid("direction")
        }
        let world = try multiply(inverseQ, normalized)
        let processed = try multiply(inverseA, world)
        guard processed.magnitude > 1e-12, let result = processed.normalized() else {
            throw RangeSourceCameraSkyError.invalid("processed-direction")
        }
        return result
    }

    func rawEnvironmentUV(fromNativeDirection native: Vector3D) throws -> (Float, Float)? {
        guard program.schemaID == RangeBakedSourceCameraSkyProgram.expectedRawSchemaID else {
            return nil
        }
        guard native.isFinite, native.magnitude > 1e-12 else {
            throw RangeSourceCameraSkyError.invalid("direction")
        }
        // The captured GLSL normalizes in float precision before applying the
        // identity-A raw environment mapping. Keep the branch and conversion
        // order explicit; axes intentionally return (0,0), not atan2 output.
        let nx = Float(native.x), ny = Float(native.y), nz = Float(native.z)
        let length = sqrtf(nx * nx + ny * ny + nz * nz)
        guard length.isFinite, length > 0 else {
            throw RangeSourceCameraSkyError.invalid("direction")
        }
        let normalized = SIMD3(nx / length, ny / length, nz / length)
        let world = try multiplyFloat(inverseQ, normalized)
        let x = world.x, y = world.y, z = world.z
        if x == 0 || y == 0 {
            return (0, 0)
        }
        let horizontal = hypotf(x, y)
        guard horizontal.isFinite, horizontal > 0 else {
            throw RangeSourceCameraSkyError.invalid("raw-horizontal")
        }
        let pi = Float(Double.pi)
        let u = -atan2f(y, x) / (2 * pi) + 0.5
        let v = atan2f(z, horizontal) / pi + 0.5
        guard u.isFinite, v.isFinite else {
            throw RangeSourceCameraSkyError.invalid("raw-uv")
        }
        return (u, v)
    }

    private func multiplyFloat(_ matrix: [Double], _ value: SIMD3<Float>) throws -> SIMD3<Float> {
        let result = SIMD3(
            Float(matrix[0]) * value.x + Float(matrix[3]) * value.y + Float(matrix[6]) * value.z,
            Float(matrix[1]) * value.x + Float(matrix[4]) * value.y + Float(matrix[7]) * value.z,
            Float(matrix[2]) * value.x + Float(matrix[5]) * value.y + Float(matrix[8]) * value.z)
        guard result.x.isFinite, result.y.isFinite, result.z.isFinite else {
            throw RangeSourceCameraSkyError.invalid("raw-basis-result")
        }
        return result
    }

    private func multiply(_ matrix: [Double], _ value: Vector3D) throws -> Vector3D {
        let result = Vector3D(
            matrix[0] * value.x + matrix[3] * value.y + matrix[6] * value.z,
            matrix[1] * value.x + matrix[4] * value.y + matrix[7] * value.z,
            matrix[2] * value.x + matrix[5] * value.y + matrix[8] * value.z)
        guard result.isFinite else { throw RangeSourceCameraSkyError.invalid("matrix-result") }
        return result
    }
}
