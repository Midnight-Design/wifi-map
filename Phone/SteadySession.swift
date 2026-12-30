import ARKit

/// RoomPlan moves the shared session's origin to the phone every time a room starts,
/// which stacks each room on the first. Nothing in its API turns that off (measured
/// on iOS 27), so this session refuses the move. Rooms 20 m from the origin still scan.
final class SteadySession: ARSession {
    override func setWorldOrigin(relativeTransform: simd_float4x4) {}
    func restart(_ c: ARConfiguration) { run(c, options: [.resetTracking, .removeExistingAnchors]) }
}
