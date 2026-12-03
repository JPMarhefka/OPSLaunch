// SPDX-License-Identifier: AGPL-3.0-or-later

/// Static scene assembly policy for the source-owned dynamic shot ball.
/// Matching is deliberately exact; pyramid balls and other authored objects
/// are retained even when their names contain "ball".
public enum Native29StaticInstancePolicy {
    public static let gameplayShotBallInstanceID = "obj-shot-teed-ball-4836"

    public static func includeInStaticAssembly(instanceID: String) -> Bool {
        instanceID != gameplayShotBallInstanceID
    }
}
