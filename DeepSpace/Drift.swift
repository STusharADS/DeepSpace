//
//  Drift.swift
//  DeepSpace
//
//  Slow motion for the asteroids: a near rock circles a fixed spot and tumbles; a far
//  belt group (whose origin is at the viewer) just turns, which swings the whole group
//  around you. Rocks never meet, because build_space.py spaced their circles apart.
//

import RealityKit
import simd

struct DriftComponent: Component {
    /// Centre of the drift circle (world space). Unused when wobbleRadius is 0.
    var center: SIMD3<Float> = .zero
    var wobbleA: SIMD3<Float> = [1, 0, 0]
    var wobbleB: SIMD3<Float> = [0, 0, 1]
    var wobbleRadius: Float = 0
    /// Radians per second around the drift circle.
    var wobbleSpeed: Float = 0
    var phase: Float = 0
    /// World-space axis the entity turns about, and how fast (radians per second).
    var spinAxis: SIMD3<Float> = [0, 1, 0]
    var spinSpeed: Float = 0

    var wobblePosition: SIMD3<Float> {
        center + wobbleRadius * (cos(phase) * wobbleA + sin(phase) * wobbleB)
    }
}

final class DriftSystem: System {
    private static let query = EntityQuery(where: .has(DriftComponent.self))
    /// Set from the window's "Asteroids drift" switch.
    static var isPaused = false

    required init(scene: RealityKit.Scene) {}

    func update(context: SceneUpdateContext) {
        let dt = Float(min(context.deltaTime, 0.1))
        guard dt > 0, !Self.isPaused else { return }
        for entity in context.entities(matching: Self.query, updatingSystemWhen: .rendering) {
            guard var drift = entity.components[DriftComponent.self] else { continue }
            if drift.wobbleRadius > 0 {
                drift.phase += drift.wobbleSpeed * dt
                entity.position = drift.wobblePosition
                entity.components.set(drift)
            }
            if drift.spinSpeed != 0 {
                // Entities with drift are children of the identity "World" entity, so local is world.
                entity.orientation = simd_quatf(angle: drift.spinSpeed * dt, axis: drift.spinAxis) * entity.orientation
            }
        }
    }
}
