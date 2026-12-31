import SceneKit
import SurveyKit
import SwiftUI

/// A small 3D model of the current floor with a dot for the user and one for each Wi-Fi scan. Orange floor was missed.
struct MiniMap: UIViewRepresentable {
    let t: Tracker
    func makeCoordinator() -> Model { Model(t) }
    func makeUIView(context: Context) -> SCNView { context.coordinator.view }
    func updateUIView(_ v: SCNView, context: Context) {}
    static func dismantleUIView(_ v: SCNView, coordinator: Model) { coordinator.timer?.invalidate() }

    @MainActor final class Model {
        let view = SCNView(), t: Tracker
        var timer: Timer?
        private let walls = SCNNode(), spots = SCNNode(), missed = SCNNode(), me = SCNNode(), eye = SCNNode()
        private var shown = "", ticks = 0, patches: [SIMD3<Float>] = []

        init(_ t: Tracker) {
            self.t = t
            let s = SCNScene(); view.scene = s; view.backgroundColor = UIColor(white: 0.07, alpha: 0.82); view.isUserInteractionEnabled = false; view.antialiasingMode = .multisampling2X
            for n in [missed, walls, spots, me, eye] { s.rootNode.addChildNode(n) }
            let dot = SCNSphere(radius: 0.22); dot.firstMaterial = Self.flat(UIColor(red: 0.2, green: 0.55, blue: 0.93, alpha: 1)); me.addChildNode(SCNNode(geometry: dot))
            let nose = SCNNode(geometry: SCNCone(topRadius: 0, bottomRadius: 0.16, height: 0.35)); nose.geometry?.firstMaterial = Self.flat(.white)
            nose.position = SCNVector3(0, 0, -0.4); nose.eulerAngles.x = -.pi / 2; me.addChildNode(nose); me.isHidden = true
            let c = SCNCamera(); c.usesOrthographicProjection = true; c.orthographicScale = 4; c.zNear = 0.1; c.zFar = 100; eye.camera = c; view.pointOfView = eye
            eye.eulerAngles = SCNVector3(-1.05, 0, 0)
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        }
        private static func flat(_ c: UIColor) -> SCNMaterial { let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = c; m.isDoubleSided = true; return m }

        private func tick() {
            ticks += 1
            if let p = t.me {
                me.isHidden = false; me.simdPosition = p.p; me.eulerAngles.y = p.yaw
                // Looks down at the user from behind the house's south side.
                eye.simdPosition = p.p + SIMD3(0, 20 * sin(1.05), 20 * cos(1.05))
            } else { me.isHidden = true }
            if ticks % 5 == 1 { rebuild() }
        }

        /// One flat square for each piece of floor that was missed.
        private func paint(_ at: [SIMD3<Float>]) {
            guard at != patches else { return }
            patches = at; missed.geometry = nil; guard !at.isEmpty else { return }
            let r = Coverage.step / 2, up: Float = 0.02
            let v = at.flatMap { c in [(-r, -r), (r, -r), (r, r), (-r, r)].map { SCNVector3(c.x + $0.0, c.y + up, c.z + $0.1) } }
            let i = at.indices.flatMap { n in [0, 2, 1, 0, 3, 2].map { Int32(n * 4 + $0) } }
            let g = SCNGeometry(sources: [SCNGeometrySource(vertices: v)], elements: [SCNGeometryElement(indices: i, primitiveType: .triangles)])
            g.firstMaterial = Self.flat(UIColor(red: 0.95, green: 0.45, blue: 0.19, alpha: 0.75)); missed.geometry = g
        }
        private func rebuild() {
            let y = me.simdPosition.y
            func here(_ h: Float) -> Bool { abs(h - y) < 1.7 }
            paint(t.gaps.isEmpty ? [] : t.coverage.map { c in c.missed().joined().map { c.cells[$0] }.filter { here($0.y + 1.2) } } ?? [])
            let w = t.miniWalls.filter { $0.kind == .wall && here($0.m[13]) }, s = t.spots.filter { here($0[1]) }
            let key = "\(s.count)/" + w.map { String(format: "%.1f,%.1f,%.1f", $0.m[12], $0.m[14], $0.w) }.joined(separator: ";")
            guard key != shown else { return }
            shown = key
            walls.childNodes.forEach { $0.removeFromParentNode() }; spots.childNodes.forEach { $0.removeFromParentNode() }
            let paint = Self.flat(UIColor(white: 0.9, alpha: 0.35)), white = Self.flat(.white)
            for q in w {
                let b = SCNBox(width: CGFloat(q.w), height: CGFloat(q.h), length: 0.08, chamferRadius: 0); b.firstMaterial = paint
                let n = SCNNode(geometry: b); if let m = simd_float4x4(flat: q.m) { n.simdTransform = m }; walls.addChildNode(n)
            }
            for p in s { let g = SCNSphere(radius: 0.13); g.firstMaterial = white; let n = SCNNode(geometry: g); n.simdPosition = p.vec3; spots.addChildNode(n) }
        }
    }
}
