// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation
import OPSLaunchCore

/// The selected neighborhood is intentionally returned even when one view
/// wins. The renderer uses a bounded bilinear neighborhood for a complementary
/// screen-pixel choice during a camera pan; it never multiplies cards' alpha
/// by blend weights.
public struct RangeFixedFanNeighbor: Equatable, Sendable {
    public let view: RangeBakedFixedFanView
    public let weight: Double
    public let angularDistance: Double
}

public struct RangeFixedFanSelection: Equatable, Sendable {
    public let primary: RangeBakedFixedFanView
    public let secondary: RangeBakedFixedFanView
    public let selected: RangeBakedFixedFanView
    public let primaryWeight: Double
    public let secondaryWeight: Double
    public let rayHash: Double
    public let neighbors: [RangeFixedFanNeighbor]
    /// True only when `rayHash` came from the exact screen-pixel ownership
    /// key used by Metal.  Planner selections use a representative camera-ray
    /// key because they have no fragment pixel; those selections describe the
    /// residency neighborhood, not an exact fragment owner.
    public let ownershipHashIsScreenPixel: Bool

    public init(primary: RangeBakedFixedFanView, secondary: RangeBakedFixedFanView,
                selected: RangeBakedFixedFanView, primaryWeight: Double,
                secondaryWeight: Double, rayHash: Double,
                neighbors: [RangeFixedFanNeighbor] = [],
                ownershipHashIsScreenPixel: Bool = false) {
        self.primary=primary; self.secondary=secondary; self.selected=selected
        self.primaryWeight=primaryWeight; self.secondaryWeight=secondaryWeight; self.rayHash=rayHash
        self.neighbors=neighbors; self.ownershipHashIsScreenPixel=ownershipHashIsScreenPixel
    }
}

/// The two adjacent authored-light shelves used by the fixed-fan shader.
/// Indices are in manifest `grid.lightBucketIDs` order.  The weight applies
/// only to the light response; card ownership and the independent
/// source-Random endpoint interpolation remain separate operations.
public struct RangeFixedFanLightInterpolation: Equatable, Sendable {
    public let lowerIndex: Int
    public let upperIndex: Int
    public let weight: Double

    public init(lowerIndex: Int, upperIndex: Int, weight: Double) {
        self.lowerIndex = lowerIndex
        self.upperIndex = upperIndex
        self.weight = weight
    }
}

public enum RangeFixedFanSelector {
    /// Returns the floor bucket, wrapped upper bucket, and normalized linear
    /// weight for a continuous authored-light yaw.  This is the portable
    /// equation mirrored by the Metal fragment path.  Keeping the helper in
    /// the shared selector prevents planner tie/negative-yaw behavior from
    /// diverging from the renderer at the 0/360 seam.
    public static func lightInterpolation(yawDegrees: Double,
                                           lightBucketCount: Int) -> RangeFixedFanLightInterpolation? {
        guard yawDegrees.isFinite, lightBucketCount > 0 else { return nil }
        let spacing = 360.0 / Double(lightBucketCount)
        let wrapped = yawDegrees.truncatingRemainder(dividingBy: 360.0)
        let normalized = wrapped < 0 ? wrapped + 360.0 : wrapped
        let raw = normalized / spacing
        let lower = Int(floor(raw))
        let lowerIndex = ((lower % lightBucketCount) + lightBucketCount) % lightBucketCount
        let upperIndex = (lowerIndex + 1) % lightBucketCount
        let weight = min(1.0, max(0.0, raw - floor(raw)))
        guard weight.isFinite else { return nil }
        return RangeFixedFanLightInterpolation(lowerIndex: lowerIndex,
                                               upperIndex: upperIndex,
                                               weight: weight)
    }

    /// UV1 is the numeric card identity consumed by the Metal grid. Published
    /// cards use `fan-card-N-...` IDs; diagnostic fixtures may use textual IDs,
    /// for which lexical order remains the stable fallback. This keeps CPU
    /// ownership intervals aligned with Metal's numeric card sort while making
    /// manifest serialization order irrelevant.
    private static func stableCardSortKey(_ view: RangeBakedFixedFanView) -> (Int, String) {
        let components = view.id.split(separator: "-")
        if components.count >= 3,
           components[0].lowercased() == "fan",
           components[1].lowercased() == "card",
           let numeric = Int(String(components[2])), numeric >= 0 {
            return (numeric, view.id)
        }
        return (Int.max, view.id)
    }

    private static func stableCardComesBefore(_ lhs: RangeBakedFixedFanView, _ rhs: RangeBakedFixedFanView) -> Bool {
        let left = stableCardSortKey(lhs), right = stableCardSortKey(rhs)
        return left.0 == right.0 ? left.1 < right.1 : left.0 < right.0
    }

    private static func direction(azimuth: Double, elevation: Double) -> Vector3D? {
        guard azimuth.isFinite, elevation.isFinite else { return nil }
        let az = azimuth * .pi / 180
        let el = elevation * .pi / 180
        let c = cos(el)
        return Vector3D(sin(az) * c, sin(el), -cos(az) * c).normalized()
    }

    /// The regular grid is expressed in the same physical camera-direction
    /// convention as `direction`: azimuth 0/elevation 0 is local -Z.  This is
    /// deliberately separate from the card-basis validation below.  A source
    /// producer that captured +Z cards for an -Z label is rejected as an
    /// unqualified row and falls back to the source hero.
    private static func gridDirection(azimuth: Double, elevation: Double) -> Vector3D? {
        direction(azimuth: azimuth, elevation: elevation)
    }

    private static func gridQualifiedRows(contract: RangeBakedFixedFanContract, bucketIndex: Int) -> [Int] {
        guard let grid = contract.grid else { return [] }
        var rows: [Int] = []
        for row in 0..<grid.elevationCount {
            let offset = grid.rowOffsets[row]
            let count = grid.rowAzimuthCounts[row]
            guard count > 0 else { continue }
            var qualified = true
            for localIndex in 0..<count {
                let index = bucketIndex * grid.viewCount + offset + localIndex
                guard index >= 0, index < contract.views.count,
                      let expected = gridDirection(azimuth: contract.views[index].azimuthDegrees,
                                                   elevation: contract.views[index].elevationDegrees),
                      let normal = contract.views[index].canonicalBasis.normal.normalized(),
                      normal.dot(expected) >= 0.995 else {
                    qualified = false
                    break
                }
            }
            if qualified { rows.append(row) }
        }
        return rows
    }

    private static func poleCoverageAllows(contract: RangeBakedFixedFanContract,
                                           topElevation: Double,
                                           requestedElevation: Double) -> Bool {
        guard requestedElevation > topElevation + 1.0e-6 else { return true }
        guard let policy = contract.poleCoveragePolicy,
              policy.coversPole,
              policy.maxAngularErrorDegrees.isFinite,
              policy.maxAngularErrorDegrees >= 0,
              policy.maxAngularErrorDegrees <= 180 else { return false }
        if policy.mode == "captured-pole" {
            return topElevation >= 90 - 1.0e-6
        }
        guard policy.mode == "bounded-approximation" else { return false }
        return requestedElevation - topElevation <= policy.maxAngularErrorDegrees + 1.0e-6
    }

    /// Returns a bounded set of neighboring grid tiles.  The grid is regular
    /// and bucket-major, so this performs a constant amount of row/azimuth
    /// arithmetic instead of scanning every captured plane per camera update.
    private static func gridCandidates(contract: RangeBakedFixedFanContract,
                                        azimuthDegrees: Double,
                                        elevationDegrees: Double,
                                        lightBucketID: String?) -> [RangeBakedFixedFanView]? {
        guard let grid = contract.grid,
              let requested = direction(azimuth: azimuthDegrees, elevation: elevationDegrees) else { return nil }
        let bucketIndex: Int
        if let lightBucketID {
            guard let index = grid.lightBucketIDs.firstIndex(of: lightBucketID) else { return nil }
            bucketIndex = index
        } else {
            guard grid.lightBucketIDs.count == 1 else { return nil }
            bucketIndex = 0
        }
        guard grid.rowOffsets.count == grid.elevationCount,
              grid.rowAzimuthCounts.count == grid.elevationCount else { return nil }
        let qualifiedRows = gridQualifiedRows(contract: contract, bucketIndex: bucketIndex)
        guard !qualifiedRows.isEmpty else { return nil }
        let topElevation = qualifiedRows.map { grid.elevationDegrees[$0] }.max() ?? -90
        guard poleCoverageAllows(contract: contract, topElevation: topElevation, requestedElevation: elevationDegrees) else { return nil }
        let rows = qualifiedRows.map { ($0, grid.elevationDegrees[$0]) }.sorted {
            let left = abs($0.1 - elevationDegrees), right = abs($1.1 - elevationDegrees)
            return left == right ? $0.0 < $1.0 : left < right
        }.prefix(2)
        var indexes = Set<Int>()
        for (row, _) in rows {
            let offset = grid.rowOffsets[row]
            let count = grid.rowAzimuthCounts[row]
            let firstIndex = bucketIndex * grid.viewCount + offset
            guard count > 0, offset >= 0, firstIndex >= 0, firstIndex < contract.views.count else { return nil }
            let step = count > 1 ? 360 / Double(count) : 0
            let firstAzimuth = row < grid.rowAzimuthDegrees.count ? grid.rowAzimuthDegrees[row] : contract.views[firstIndex].azimuthDegrees
            var raw = step > 0 ? (azimuthDegrees - firstAzimuth) / step : 0
            if count > 1 { raw = raw.truncatingRemainder(dividingBy: Double(count)); if raw < 0 { raw += Double(count) } }
            let low = max(0, min(count - 1, Int(floor(raw))))
            let high = count > 1 ? (low + 1) % count : low
            indexes.insert(offset + low); indexes.insert(offset + high)
        }
        return indexes.compactMap { index in
            guard index >= 0 && index < grid.viewCount else { return nil }
            return contract.views[bucketIndex * grid.viewCount + index]
        }
    }

    private static func angularDistance(_ a: Vector3D, _ b: Vector3D) -> Double {
        acos(min(1, max(-1, a.dot(b))))
    }

    private static func gridBilinearNeighbors(contract: RangeBakedFixedFanContract,
                                              azimuthDegrees: Double,
                                              elevationDegrees: Double,
                                              lightBucketID: String?) -> [RangeFixedFanNeighbor]? {
        guard let grid = contract.grid,
              let requested = gridDirection(azimuth: azimuthDegrees, elevation: elevationDegrees),
              grid.elevationDegrees.count >= 1,
              grid.rowOffsets.count == grid.elevationCount,
              grid.rowAzimuthCounts.count == grid.elevationCount else { return nil }
        let bucketIndex: Int
        if let lightBucketID {
            guard let index = grid.lightBucketIDs.firstIndex(of: lightBucketID) else { return nil }
            bucketIndex = index
        } else {
            guard grid.lightBucketIDs.count == 1 else { return nil }
            bucketIndex = 0
        }
        let qualifiedRows = gridQualifiedRows(contract: contract, bucketIndex: bucketIndex)
        guard !qualifiedRows.isEmpty else { return nil }
        let topElevation = qualifiedRows.map { grid.elevationDegrees[$0] }.max() ?? -90
        guard poleCoverageAllows(contract: contract, topElevation: topElevation, requestedElevation: elevationDegrees) else { return nil }
        var lowRow = qualifiedRows[0], highRow = qualifiedRows[0], vertical = 0.0
        if elevationDegrees <= grid.elevationDegrees[qualifiedRows[0]] {
            lowRow = qualifiedRows[0]; highRow = lowRow
        } else if elevationDegrees >= grid.elevationDegrees[qualifiedRows[qualifiedRows.count - 1]] {
            lowRow = qualifiedRows[qualifiedRows.count - 1]; highRow = lowRow
        } else {
            for rowIndex in 0..<(qualifiedRows.count - 1) {
                let row = qualifiedRows[rowIndex], nextRow = qualifiedRows[rowIndex + 1]
                guard elevationDegrees >= grid.elevationDegrees[row] && elevationDegrees <= grid.elevationDegrees[nextRow] else { continue }
                lowRow = row; highRow = nextRow
                vertical = (elevationDegrees - grid.elevationDegrees[row]) / max(1e-9, grid.elevationDegrees[nextRow] - grid.elevationDegrees[row])
                break
            }
        }
        func rowAzimuth(_ row: Int) -> [(index: Int, weight: Double)]? {
            let offset = grid.rowOffsets[row], count = grid.rowAzimuthCounts[row]
            let firstIndex = bucketIndex * grid.viewCount + offset
            guard count > 0, firstIndex >= 0, firstIndex < contract.views.count else { return nil }
            if count == 1 { return [(offset, 1)] }
            let step = 360.0 / Double(count)
            let firstAz = row < grid.rowAzimuthDegrees.count ? grid.rowAzimuthDegrees[row] : contract.views[firstIndex].azimuthDegrees
            var raw = (azimuthDegrees - firstAz) / step
            raw = raw.truncatingRemainder(dividingBy: Double(count)); if raw < 0 { raw += Double(count) }
            let low = max(0, min(count - 1, Int(floor(raw))))
            let high = (low + 1) % count
            let horizontal = raw - floor(raw)
            return [(offset + low, 1 - horizontal), (offset + high, horizontal)]
        }
        guard let lowAz = rowAzimuth(lowRow), let highAz = rowAzimuth(highRow) else { return nil }
        var values: [String: (view: RangeBakedFixedFanView, weight: Double, distance: Double)] = [:]
        func add(_ rowAz: [(index: Int, weight: Double)], rowWeight: Double) {
            for entry in rowAz {
                guard entry.weight > 0 else { continue }
                let index = entry.index
                let viewIndex = bucketIndex * grid.viewCount + index
                guard index >= 0 && index < grid.viewCount,
                      viewIndex >= 0 && viewIndex < contract.views.count else { continue }
                let view = contract.views[viewIndex]
                guard
                      let candidate = gridDirection(azimuth: view.azimuthDegrees, elevation: view.elevationDegrees) else { continue }
                let weight = rowWeight * entry.weight
                let distance = angularDistance(requested, candidate)
                if let old = values[view.id] {
                    values[view.id] = (view, old.weight + weight, distance)
                } else {
                    values[view.id] = (view, weight, distance)
                }
            }
        }
        add(lowAz, rowWeight: lowRow == highRow ? 1 : 1 - vertical)
        add(highAz, rowWeight: lowRow == highRow ? 0 : vertical)
        let total = values.values.reduce(0) { $0 + $1.weight }
        guard total > 0 else { return nil }
        // Card ownership must be invariant to manifest/atlas serialization
        // order.  Stable IDs define the canonical A/B meaning shared with
        // the portable and Metal consumers; insertion order is not an
        // identity contract.
        return values.values.sorted { leftValue, rightValue in
            stableCardComesBefore(leftValue.view, rightValue.view)
        }.map {
            RangeFixedFanNeighbor(view: $0.view, weight: $0.weight / total, angularDistance: $0.distance)
        }
    }

    private static func selectedNeighbor(_ neighbors: [RangeFixedFanNeighbor], hash: Double) -> RangeBakedFixedFanView? {
        guard !neighbors.isEmpty else { return nil }
        var cursor = 0.0
        for neighbor in neighbors {
            cursor += neighbor.weight
            if hash < cursor || neighbor.view.id == neighbors.last?.view.id { return neighbor.view }
        }
        return neighbors[0].view
    }

    /// Deterministic fragment ownership hash shared with the Metal fixed-fan
    /// surface and the portable contract validator.  The input is the
    /// non-negative integer `screen_position().xy` pixel coordinate; keeping
    /// this separate from `rayHash` avoids mixing a CPU pair-ranking helper
    /// with the per-fragment coverage decision.
    public static func screenPixelHash(x: Int, y: Int) -> Double {
        let ux = UInt32(truncatingIfNeeded: x)
        let uy = UInt32(truncatingIfNeeded: y)
        var value = (ux &* 73856093) ^ (uy &* 19349663) ^ 0x9e3779b9
        value = (value ^ (value >> 16)) &* 2246822519
        return Double(value) / 4294967296.0
    }

    /// Returns the true 3D angular error to the nearest card in the requested
    /// light bucket.  This is shared by planner admission and pair selection
    /// so a finite candidate fan cannot be selected outside its qualified
    /// view domain.
    public static func minimumAngularDistance(contract: RangeBakedFixedFanContract,
                                              azimuthDegrees: Double,
                                              elevationDegrees: Double,
                                              lightBucketID: String?) -> Double? {
        if contract.grid != nil {
            guard let requested = gridDirection(azimuth: azimuthDegrees, elevation: elevationDegrees),
                  let candidates = gridCandidates(contract: contract, azimuthDegrees: azimuthDegrees, elevationDegrees: elevationDegrees, lightBucketID: lightBucketID),
                  !candidates.isEmpty else { return nil }
            return candidates.compactMap { gridDirection(azimuth: $0.azimuthDegrees, elevation: $0.elevationDegrees).map { angularDistance(requested, $0) } }.min()
        }
        let buckets = Set(contract.views.map(\.lightBucketID))
        guard lightBucketID != nil || buckets.count <= 1 else { return nil }
        let candidates = contract.views.filter { lightBucketID == nil || $0.lightBucketID == lightBucketID }
        guard !candidates.isEmpty else { return nil }
        func direction(azimuth: Double, elevation: Double) -> Vector3D? {
            guard azimuth.isFinite, elevation.isFinite else { return nil }
            let az = azimuth * .pi / 180
            let el = elevation * .pi / 180
            let c = cos(el)
            return Vector3D(sin(az) * c, sin(el), -cos(az) * c).normalized()
        }
        guard let requested = direction(azimuth: azimuthDegrees, elevation: elevationDegrees) else { return nil }
        return candidates.compactMap { view in
            guard let candidate = direction(azimuth: view.azimuthDegrees, elevation: view.elevationDegrees) else { return nil }
            return acos(min(1, max(-1, requested.dot(candidate))))
        }.min()
    }

    public static func choose(contract: RangeBakedFixedFanContract,
                               azimuthDegrees: Double,
                               elevationDegrees: Double,
                               lightBucketID: String?,
                               cameraRay: Vector3D,
                               screenPixel: (x: Int, y: Int)? = nil) -> RangeFixedFanSelection? {
        if contract.grid != nil {
            guard let requested = direction(azimuth: azimuthDegrees, elevation: elevationDegrees),
                  let neighbors = gridBilinearNeighbors(contract: contract, azimuthDegrees: azimuthDegrees, elevationDegrees: elevationDegrees, lightBucketID: lightBucketID),
                  !neighbors.isEmpty else { return nil }
            let nearest = neighbors.map(\.angularDistance).min() ?? .infinity
            if let maximum = contract.maxAngularErrorDegrees, nearest > maximum * .pi / 180 + 1.0e-9 { return nil }
            let hash = screenPixel.map { screenPixelHash(x: $0.x, y: $0.y) } ?? rayHash(cameraRay)
            guard let selected = selectedNeighbor(neighbors, hash: hash) else { return nil }
            let primary = neighbors[0].view, secondary = neighbors.count > 1 ? neighbors[1].view : primary
            return RangeFixedFanSelection(primary: primary, secondary: secondary, selected: selected,
                                          primaryWeight: neighbors[0].weight,
                                          secondaryWeight: neighbors.count > 1 ? neighbors[1].weight : 0,
                                          rayHash: hash, neighbors: neighbors,
                                          ownershipHashIsScreenPixel: screenPixel != nil)
        }
        // A nil bucket is only safe when the contract contains one lighting
        // environment.  Pairing two prelit captures by camera angle alone
        // silently changes the authored world-light direction.
        let buckets = Set(contract.views.map(\.lightBucketID))
        guard lightBucketID != nil || buckets.count <= 1 else { return nil }
        let candidates = contract.views.filter { lightBucketID == nil || $0.lightBucketID == lightBucketID }
        guard candidates.count >= 2 else { return nil }
        if let maximum = contract.maxAngularErrorDegrees,
           let nearest = minimumAngularDistance(contract: contract,
                                                 azimuthDegrees: azimuthDegrees,
                                                 elevationDegrees: elevationDegrees,
                                                 lightBucketID: lightBucketID),
           nearest > maximum * .pi / 180 + 1.0e-9 {
            return nil
        }
        // Compare actual unit directions rather than treating azimuth and
        // elevation as a flat Euclidean chart.  The chart degenerates at the
        // poles (all azimuths are the same view there), and its wraparound
        // distance can choose the wrong card near +/-180 degrees.  The
        // direction convention is the runtime RK frame: forward is -Z.
        func direction(azimuth: Double, elevation: Double) -> Vector3D? {
            guard azimuth.isFinite, elevation.isFinite else { return nil }
            let az = azimuth * .pi / 180
            let el = elevation * .pi / 180
            let c = cos(el)
            return Vector3D(sin(az) * c, sin(el), -cos(az) * c).normalized()
        }
        guard let requested = direction(azimuth: azimuthDegrees, elevation: elevationDegrees) else { return nil }
        func angularDistance(_ view: RangeBakedFixedFanView) -> Double {
            guard let candidate = direction(azimuth: view.azimuthDegrees, elevation: view.elevationDegrees) else { return .infinity }
            return acos(min(1, max(-1, requested.dot(candidate))))
        }
        let ordered = candidates.sorted {
            let left = angularDistance($0)
            let right = angularDistance($1)
            return left == right ? $0.id < $1.id : left < right
        }
        // Preserve one canonical primary/secondary meaning across a manifest
        // reorder.  The pair was chosen by angular relevance above; this
        // final ordering is a stable card-ID order for complementary dither.
        let pair = Array(ordered.prefix(2)).sorted { leftValue, rightValue in
            stableCardComesBefore(leftValue, rightValue)
        }
        let primary = pair[0], secondary = pair[1]
        let primaryDistance = angularDistance(primary)
        let secondaryDistance = angularDistance(secondary)
        let total = max(1e-9, primaryDistance + secondaryDistance)
        let secondaryWeight = min(1, max(0, primaryDistance / total))
        let primaryWeight = min(1, max(0, secondaryDistance / total))
        let hash = screenPixel.map { screenPixelHash(x: $0.x, y: $0.y) } ?? rayHash(cameraRay)
        let selected = hash >= primaryWeight ? secondary : primary
        return RangeFixedFanSelection(primary: primary, secondary: secondary, selected: selected,
                                      primaryWeight: primaryWeight, secondaryWeight: secondaryWeight, rayHash: hash,
                                      neighbors: [RangeFixedFanNeighbor(view: primary, weight: primaryWeight, angularDistance: primaryDistance), RangeFixedFanNeighbor(view: secondary, weight: secondaryWeight, angularDistance: secondaryDistance)],
                                      ownershipHashIsScreenPixel: screenPixel != nil)
    }

    /// This hash only sees camera-local ray ratios. Both candidate cards use
    /// it, so a pan cannot make two independently evaluated planes disagree on
    /// which fragment owns the source alpha.
    public static func rayHash(_ ray: Vector3D) -> Double {
        let z = abs(ray.z) > 1e-8 ? ray.z : -1
        // JS uses floor(x + .5); spelling this out avoids Swift's
        // tie-to-even/away-from-zero rounding differences for negative rays.
        let qx = Int(floor(ray.x / -z * 4096 + 0.5))
        let qy = Int(floor(ray.y / -z * 4096 + 0.5))
        var value = UInt32(truncatingIfNeeded: qx &* 73856093) ^ UInt32(truncatingIfNeeded: qy &* 19349663) ^ 0x9e3779b9
        value = (value ^ (value >> 16)) &* 2246822519
        // Match the portable/Metal hash's [0, 1) conversion exactly.  The
        // previous algebraically similar expression rounded through
        // UInt32.max and produced a different value at the last bits, which
        // could change the complementary owner for a CPU-only planner
        // witness when no concrete screen pixel was available.
        return Double(value) / 4294967296.0
    }
}

public struct RangeFixedFanFrame: Equatable, Sendable {
    public let worldRight: Vector3D
    public let worldUp: Vector3D
    public let worldNormal: Vector3D
    public let scale: Double
    public let quadCenter: Vector3D
    public let pivot: Vector3D
}

public enum RangeFixedFanFrameRecovery {
    public static func recover(position: Vector3D, dPdx: Vector3D, dPdy: Vector3D,
                               dUVdx: Vector3D, dUVdy: Vector3D,
                               localCenter: Vector3D, localWidth: Double = 1,
                               localHeight: Double = 1,
                               localRight: Vector3D = Vector3D(1, 0, 0),
                               localUp: Vector3D = Vector3D(0, 1, 0),
                               localNormal: Vector3D = Vector3D(0, 0, 1),
                               uv: Vector3D = Vector3D(0.5, 0.5, 0)) -> RangeFixedFanFrame? {
        let determinant = dUVdx.x * dUVdy.y - dUVdy.x * dUVdx.y
        guard determinant.isFinite, abs(determinant) > 1e-9,
              localWidth.isFinite, localWidth > 0,
              localHeight.isFinite, localHeight > 0,
              uv.x.isFinite, uv.y.isFinite,
              let canonicalRight = localRight.normalized(),
              let canonicalUp = localUp.normalized(),
              let canonicalNormal = localNormal.normalized(),
              abs(canonicalRight.dot(canonicalUp)) < 1e-4,
              abs(canonicalRight.dot(canonicalNormal)) < 1e-4,
              abs(canonicalUp.dot(canonicalNormal)) < 1e-4,
              canonicalRight.cross(canonicalUp).dot(canonicalNormal) > 0.99 else { return nil }
        let du = (dPdx * dUVdy.y - dPdy * dUVdx.y) / determinant
        let dv = (dPdy * dUVdx.x - dPdx * dUVdy.x) / determinant
        guard let worldRight = du.normalized(), let worldUp = dv.normalized(),
              let worldNormal = worldRight.cross(worldUp).normalized() else { return nil }
        let scale = 0.5 * (du.magnitude / localWidth + dv.magnitude / localHeight)
        guard scale.isFinite, scale > 0 else { return nil }
        // Recover the canonical plane center from the fragment UV before
        // applying the instance pivot.  This is the derivative form of
        // quadCenter = P - Du*(u-.5) - Dv*(v-.5); using P directly produces
        // a visible pivot drift for off-center fragments.
        let quadCenter = position - du * (uv.x - 0.5) - dv * (uv.y - 0.5)
        let localNormalComponent = localCenter.dot(canonicalNormal)
        let localRightComponent = localCenter.dot(canonicalRight)
        let localUpComponent = localCenter.dot(canonicalUp)
        let worldOffset = worldRight * (localRightComponent * scale)
            + worldUp * (localUpComponent * scale)
            + worldNormal * (localNormalComponent * scale)
        let pivot = quadCenter - worldOffset
        guard quadCenter.isFinite, pivot.isFinite else { return nil }
        return RangeFixedFanFrame(worldRight: worldRight, worldUp: worldUp,
                                  worldNormal: worldNormal, scale: scale,
                                  quadCenter: quadCenter, pivot: pivot)
    }

    /// RealityKit's USDZ import presents TexCoord2f with a vertically
    /// flipped image convention. Normalize that boundary before the shared
    /// derivative/frame equations, matching the fixed-fan Metal entry point.
    /// The regular `recover` method remains available for callers that already
    /// provide canonical bottom-origin UVs.
    public static func recoverImportedRealityKitUV(position: Vector3D,
                                                    dPdx: Vector3D,
                                                    dPdy: Vector3D,
                                                    importedDuvDx: Vector3D,
                                                    importedDuvDy: Vector3D,
                                                    importedUV: Vector3D,
                                                    localCenter: Vector3D,
                                                    localWidth: Double = 1,
                                                    localHeight: Double = 1,
                                                    localRight: Vector3D = Vector3D(1, 0, 0),
                                                    localUp: Vector3D = Vector3D(0, 1, 0),
                                                    localNormal: Vector3D = Vector3D(0, 0, 1)) -> RangeFixedFanFrame? {
        guard importedUV.x.isFinite, importedUV.y.isFinite,
              importedDuvDx.x.isFinite, importedDuvDx.y.isFinite,
              importedDuvDy.x.isFinite, importedDuvDy.y.isFinite else { return nil }
        let canonicalUV = Vector3D(importedUV.x, 1 - importedUV.y, importedUV.z)
        let canonicalDuvDx = Vector3D(importedDuvDx.x, -importedDuvDx.y, importedDuvDx.z)
        let canonicalDuvDy = Vector3D(importedDuvDy.x, -importedDuvDy.y, importedDuvDy.z)
        return recover(position: position, dPdx: dPdx, dPdy: dPdy,
                       dUVdx: canonicalDuvDx, dUVdy: canonicalDuvDy,
                       localCenter: localCenter, localWidth: localWidth,
                       localHeight: localHeight, localRight: localRight,
                       localUp: localUp, localNormal: localNormal,
                       uv: canonicalUV)
    }
}
