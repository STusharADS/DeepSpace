//
//  Pilot.swift
//  DeepSpace
//
//  Lets you fly anywhere around Saturn. You can't actually be moved, so the scene moves
//  instead: every frame we read your head (ARKit world tracking), add the flying from the
//  window's flight pad or a game controller, keep you out of Saturn, its moons and the
//  asteroids, and place the scene so you end up at the new spot.
//
//  The star sky never moves (the stars are effectively infinitely far away); everything
//  else (asteroids, Saturn, its rings and moons) is the "near" scene that you fly through.
//  Turning rotates everything around your head.
//

import ARKit
import GameController
import QuartzCore
import RealityKit
import simd
import SwiftUI

/// The egg-shaped buffer that keeps you out of an asteroid, in the rock's own
/// (unscaled) coordinates.
struct RockShapeComponent: Component {
    var center: SIMD3<Float>
    var semiAxes: SIMD3<Float>
}

/// The rocks of one merged far-belt mesh: centre (relative to the group's origin, before it
/// started turning) and bounding radius in `w`.
struct FarRockSetComponent: Component {
    var initialOrientation: simd_quatf
    var rocks: [SIMD4<Float>]
}

final class Pilot {
    /// Speeds in m/s. "Fast" grows with the open space around you, so long trips (Saturn is
    /// ~350 m away) are quick while flying among rocks stays gentle.
    var cruiseSpeed: Float = 2.5
    var fastSpeed: ClosedRange<Float> = 10...90
    var acceleration: Float = 2.0
    /// How close your head can get to an asteroid's surface, and to Saturn's cloud tops.
    var bodyRadius: Float = 0.5
    var saturnClearance: Float = 25
    var moonClearance: Float = 1.5
    /// How far you can be from Saturn's centre (the start is ~460 m out); without Saturn
    /// data, how far you can fly from the start.
    var maxDistanceFromSaturn: Float = 900
    var flightRadius: Float = 55

    private let near: Entity
    private let far: Entity
    private let controls: FlightControls
    private let rocks: [Entity]
    private let belt: [Entity]
    private let saturn: SpaceLayout.Saturn?
    private let moons: [SpaceLayout.Moon]
    private let session = ARKitSession()
    private let worldTracking = WorldTrackingProvider()
    private var subscription: EventSubscription?

    /// Your head in the near scene's own coordinates, and where you started.
    private var spot: SIMD3<Float>?
    private var start: SIMD3<Float>?
    private var yaw: Float = 0
    private var startYaw: Float = 0
    private var pitch: Float = 0
    private var lastHead: SIMD3<Float>?
    private var velocity = SIMD3<Float>.zero    // room axes, m/s
    private var clearance: Float = 10           // distance to the nearest surface ahead, m
    private var heading = SIMD3<Float>(0, 0, -1) // direction of travel, scene axes
    private var stickTurnLatched = false

    /// Where the scene was laid out from (the viewer's eye in SpaceLayout.json).
    private static let layoutEye = SIMD3<Float>(0, 1.6, 0)

    /// Called every frame with your position in the near scene (used by the sound).
    var onMove: ((SIMD3<Float>, Float) -> Void)?

    init(near: Entity, far: Entity, controls: FlightControls, rocks: [Entity], belt: [Entity],
         saturn: SpaceLayout.Saturn?, moons: [SpaceLayout.Moon]) {
        self.near = near
        self.far = far
        self.controls = controls
        self.rocks = rocks
        self.belt = belt
        self.saturn = saturn
        self.moons = moons
    }

    func start(content: RealityViewContent) async {
        #if DEBUG
        // Simulator testing: -viewYaw <deg> (right) and -viewPitch <deg> (up) start you turned.
        yaw = Float(UserDefaults.standard.double(forKey: "viewYaw")) * .pi / 180
        pitch = Float(UserDefaults.standard.double(forKey: "viewPitch")) * .pi / 180
        #endif
        startYaw = yaw
        subscription = content.subscribe(to: SceneEvents.Update.self) { [weak self] event in
            self?.update(deltaTime: Float(event.deltaTime))
        }
        guard WorldTrackingProvider.isSupported else {
            print("World tracking isn't available, so flying uses a fixed head position.")
            return
        }
        do {
            try await session.run([worldTracking])
        } catch {
            print("Couldn't start world tracking: \(error)")
        }
    }

    func stop() {
        subscription?.cancel()
        subscription = nil
        session.stop()
    }

    private func headPose() -> simd_float4x4? {
        guard worldTracking.state == .running,
              let anchor = worldTracking.queryDeviceAnchor(atTimestamp: CACurrentMediaTime()),
              anchor.isTracked else { return nil }
        return anchor.originFromAnchorTransform
    }

    private func update(deltaTime: Float) {
        let dt = min(deltaTime, 0.1)
        let pose = headPose()
        let head = pose.map { SIMD3<Float>($0.columns.3.x, $0.columns.3.y, $0.columns.3.z) } ?? Self.layoutEye
        var look = pose.map { -SIMD3<Float>($0.columns.2.x, $0.columns.2.y, $0.columns.2.z) } ?? [0, 0, -1]
        look = simd_length(look) > 1e-3 ? simd_normalize(look) : [0, 0, -1]
        var flat = SIMD3<Float>(look.x, 0, look.z)
        flat = simd_length(flat) > 1e-3 ? simd_normalize(flat) : [0, 0, -1]
        let right = SIMD3<Float>(-flat.z, 0, flat.x)

        // Flying input: x = slide right, y = rise, z = forward. Window pad plus game controller.
        var input = SIMD3<Float>(controls.strafe, controls.lift, controls.forward)
        var fast = controls.fast
        if let pad = GCController.current?.extendedGamepad {
            input.x += pad.leftThumbstick.xAxis.value
            input.z += pad.leftThumbstick.yAxis.value
            input.y += pad.rightThumbstick.yAxis.value
            input.y += (pad.rightShoulder.isPressed ? 1 : 0) - (pad.leftShoulder.isPressed ? 1 : 0)
            fast = fast || pad.rightTrigger.value > 0.5 || pad.leftThumbstickButton?.isPressed == true
            // Right stick flicks turn in 30° steps.
            let turn = pad.rightThumbstick.xAxis.value
            if abs(turn) > 0.7, !stickTurnLatched {
                yaw += turn > 0 ? FlightControls.snapTurn : -FlightControls.snapTurn
                stickTurnLatched = true
            } else if abs(turn) < 0.3 {
                stickTurnLatched = false
            }
            if pad.buttonY.isPressed { controls.returnToStartRequested = true }
        }
        #if DEBUG
        input += autoFlyInput(deltaTime: dt, fast: &fast)
        #endif
        if simd_length(input) > 1 { input = simd_normalize(input) }
        let speed = fast ? min(max(0.5 * clearance, fastSpeed.lowerBound), fastSpeed.upperBound)
                         : min(max(0.08 * clearance, cruiseSpeed), 10)
        let target = (right * input.x + SIMD3<Float>(0, 1, 0) * input.y + look * input.z) * speed
        velocity += (target - velocity) * min(1, dt * acceleration)

        // Turning from the window buttons.
        if controls.pendingTurn != 0 {
            yaw += controls.pendingTurn
            controls.pendingTurn = 0
        }

        // Back to where you started.
        if controls.returnToStartRequested {
            controls.returnToStartRequested = false
            if let start { spot = start }
            yaw = startYaw
            velocity = .zero
            lastHead = head
        }

        // How you moved this frame (real head movement plus flying), in the scene's own axes.
        let rotation = simd_quatf(angle: -pitch, axis: [1, 0, 0]) * simd_quatf(angle: yaw, axis: [0, 1, 0])
        var moved = velocity * dt
        if let lastHead { moved += head - lastHead }
        lastHead = head
        #if DEBUG
        if spot == nil, let preset = debugStartBelowRings() {
            spot = preset
            start = preset
        }
        #endif
        let current = spot ?? rotation.inverse.act(head - Self.layoutEye) + Self.layoutEye
        let travel = rotation.inverse.act(simd_length(velocity) > 0.3 ? velocity : look)
        heading = simd_length(travel) > 1e-4 ? simd_normalize(travel) : [0, 0, -1]
        let newSpot = resolve(spot == nil ? current : current + rotation.inverse.act(moved))
        if start == nil { start = newSpot }
        spot = newSpot

        // Place the near scene so `newSpot` sits at your head; turn the star sky with it.
        near.transform = Transform(scale: .one, rotation: rotation, translation: head - rotation.act(newSpot))
        far.transform = Transform(scale: .one, rotation: rotation, translation: Self.layoutEye - rotation.act(Self.layoutEye))
        onMove?(newSpot, dt)

        #if DEBUG
        logTimer += dt
        if logTimer > 2 {
            logTimer = 0
            let travelled = start.map { simd_distance(newSpot, $0) } ?? 0
            let toSaturn = saturn.map { simd_distance(newSpot, $0.center.vector) - $0.radiusEquator } ?? 0
            let ringHeight = saturn.map { simd_dot(newSpot - $0.center.vector, simd_normalize($0.pole.vector)) } ?? 0
            print(String(format: "Pilot: %.0f m from the start, %.0f m above Saturn's cloud tops, %.0f m %@ the ring plane, speed %.1f m/s, clearance %.0f m, turned %.0f°, head tracked: %@",
                         travelled, toSaturn, abs(ringHeight), ringHeight >= 0 ? "above" : "below", simd_length(velocity),
                         clearance, yaw * 180 / .pi, pose == nil ? "no" : "yes"))
        }
        #endif
    }

    /// Moves a desired spot to the nearest place you're allowed to be: inside the flight
    /// area and outside Saturn, its moons and every asteroid. Also measures the clearance
    /// to the nearest surface (which sets how fast "Fast" is).
    private func resolve(_ desired: SIMD3<Float>) -> SIMD3<Float> {
        var spot = desired
        if let saturn {
            let center = saturn.center.vector
            let offset = spot - center
            let distance = simd_length(offset)
            if distance > maxDistanceFromSaturn {
                spot = center + offset * (maxDistanceFromSaturn / distance)
            }
        } else if let start {
            let offset = spot - start
            let distance = simd_length(offset)
            if distance > flightRadius {
                spot = start + offset * (flightRadius / distance)
            }
        }

        var nearest: Float = 1e6
        for _ in 0..<2 {
            nearest = 1e6
            // Asteroids near the start: egg shapes that tumble with the rocks.
            for rock in rocks {
                guard let shape = rock.components[RockShapeComponent.self] else { continue }
                let t = rock.transform                     // relative to the near scene
                let scale = max(t.scale.x, 1e-3)
                let local = t.rotation.inverse.act(spot - t.translation) / scale - shape.center
                let semi = shape.semiAxes + SIMD3<Float>(repeating: bodyRadius / scale)
                let q = local / semi
                let length = simd_length(q)
                if ahead(t.translation, radius: semi.max() * scale, from: spot) {
                    nearest = min(nearest, (length - 1) * semi.min() * scale)
                }
                if length < 1 {
                    let outward = length > 1e-4 ? q / length : SIMD3<Float>(0, 1, 0)
                    spot = t.translation + t.rotation.act((outward * semi + shape.center) * scale)
                    velocity *= 0.6
                }
            }
            // The distant belt: spheres that turn with their group.
            for group in belt {
                guard let set = group.components[FarRockSetComponent.self] else { continue }
                let t = group.transform
                let turned = t.rotation * set.initialOrientation.inverse
                for rock in set.rocks {
                    let center = t.translation + turned.act(SIMD3<Float>(rock.x, rock.y, rock.z))
                    let radius = rock.w * 0.9 + bodyRadius
                    let offset = spot - center
                    let distance = simd_length(offset)
                    if ahead(center, radius: radius, from: spot) { nearest = min(nearest, distance - radius) }
                    if distance < radius {
                        spot = center + (distance > 1e-4 ? offset / distance : SIMD3<Float>(0, 1, 0)) * radius
                        velocity *= 0.6
                    }
                }
            }
            // Saturn's moons.
            for moon in moons {
                let center = moon.center.vector
                let radius = moon.radius + moonClearance
                let offset = spot - center
                let distance = simd_length(offset)
                nearest = min(nearest, distance - radius)
                if distance < radius {
                    spot = center + (distance > 1e-4 ? offset / distance : SIMD3<Float>(0, 1, 0)) * radius
                    velocity *= 0.6
                }
            }
            // Saturn: an oblate body (flattened at the poles); stay above the cloud tops.
            if let saturn {
                let center = saturn.center.vector
                let pole = simd_normalize(saturn.pole.vector)
                let a = saturn.radiusEquator + saturnClearance
                let c = saturn.radiusPolar + saturnClearance
                let offset = spot - center
                let height = simd_dot(offset, pole)
                let equatorial = offset - height * pole
                let scaled = SIMD2<Float>(simd_length(equatorial) / a, height / c)
                let length = simd_length(scaled)
                nearest = min(nearest, (length - 1) * c)
                if length < 1 {
                    spot = center + (equatorial + height * pole) / max(length, 1e-4)
                    velocity *= 0.6
                }
                // The rings are a thin sheet you can fly through, but slow down near it.
                let ringRadius = simd_length(equatorial)
                if ringRadius > saturn.ringInner, ringRadius < saturn.ringOuter {
                    nearest = min(nearest, abs(height) + 5)
                }
            }
        }
        clearance = max(nearest, 0)
        return spot
    }

    /// True if something centred at `center` is ahead of you or alongside (not behind).
    private func ahead(_ center: SIMD3<Float>, radius: Float, from spot: SIMD3<Float>) -> Bool {
        simd_dot(center - spot, heading) > -radius
    }

    #if DEBUG
    private var logTimer: Float = 0

    /// Test hook: launch with `-startBelowRings 1` to begin 45 m under the ring plane, outside the
    /// rings, looking at Saturn (to check the rings' unlit underside).
    private func debugStartBelowRings() -> SIMD3<Float>? {
        guard UserDefaults.standard.bool(forKey: "startBelowRings"), let saturn else { return nil }
        let center = saturn.center.vector
        let pole = simd_normalize(saturn.pole.vector)
        var outward = Self.layoutEye - center
        outward -= simd_dot(outward, pole) * pole
        let position = center + simd_normalize(outward) * (saturn.ringOuter + 70) - pole * 45
        let look = simd_normalize(center - position)
        yaw = atan2(look.x, -look.z)
        pitch = asin(look.y)
        startYaw = yaw
        return position
    }

    /// Test hook: launch with `-autoFly <seconds>` to fly forward fast for that long.
    private lazy var autoFlyRemaining: Float = Float(UserDefaults.standard.double(forKey: "autoFly"))

    private func autoFlyInput(deltaTime: Float, fast: inout Bool) -> SIMD3<Float> {
        guard autoFlyRemaining > 0 else { return .zero }
        autoFlyRemaining -= deltaTime
        fast = true
        return [0, 0, 1]
    }
    #endif
}
