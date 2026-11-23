//
//  SpaceImmersiveView.swift
//  DeepSpace
//
//  Loads Space.usdz (exported from Blender with Y up / -Z forward, metres), styles it
//  (SpaceLook.swift), fills the asteroid field from SpaceLayout.json and lights it:
//  one hard Sun with shadows, and a faint image-based light made from the painted sky
//  and Saturn so the rocks' night sides catch a little Saturnshine instead of the
//  system's room lighting. The Pilot (Pilot.swift) lets you fly through the field.
//

import ImageIO
import RealityKit
import SwiftUI
import UIKit

struct SpaceImmersiveView: View {
    static let spaceID = "DeepSpace"

    @Environment(FlightControls.self) private var flight
    @State private var pilot: Pilot?

    var body: some View {
        RealityView { content in
            // Far: the star sky and the Sun's light, which only turn (the stars are effectively
            // infinitely far away). Near: everything you can fly to: the asteroids, dust,
            // Saturn, its rings and its moons.
            let world = Entity()
            world.name = "World"
            content.add(world)
            let far = Entity()
            far.name = "Far"
            let near = Entity()
            near.name = "Near"
            world.addChild(far)
            world.addChild(near)

            let space: Entity
            do {
                space = try await Entity(named: "Space", in: .main)
            } catch {
                print("Could not load Space.usdz: \(error)")
                return
            }
            far.addChild(space)
            await SpaceLook.apply(to: space)

            let light = await SpaceSetup.makeSpaceLight()
            if let light {
                far.addChild(light)
            }
            let layout = SpaceLayout.load()
            if let layout {
                AsteroidField.build(in: near, from: space, layout: layout, light: light)
            }
            // Saturn, its rings and moons join the near scene so you can fly to them.
            for name in ["Saturn", "Rings", "RingsUnder"] + SpaceLook.moons {
                if let entity = space.findEntity(named: name) {
                    near.addChild(entity, preservingWorldTransform: true)
                }
            }
            let toSun = layout?.sunDirection.vector ?? SIMD3<Float>(0.89, 0.31, 0.34)
            far.addChild(SpaceSetup.makeSun(toward: normalize(toSun)))
            near.addChild(SpaceSetup.makeDust())

            let rocks = near.children.filter { $0.components.has(RockShapeComponent.self) }
            let belt = near.children.filter { $0.components.has(FarRockSetComponent.self) }
            let pilot = Pilot(near: near, far: far, controls: flight, rocks: rocks, belt: belt,
                              saturn: layout?.saturn, moons: layout?.moons ?? [])
            // Sound: ambience all around, Saturn's voice from Saturn, ice hiss from the rings.
            let audio = SpaceAudio(saturn: layout?.saturn)
            await audio.start(far: far, near: near)
            pilot.onMove = { spot, dt in audio.update(listener: spot, deltaTime: dt) }
            self.pilot = pilot
            await pilot.start(content: content)
        }
        .onDisappear {
            pilot?.stop()
            pilot = nil
            flight.stopAll()
        }
    }
}

enum AsteroidField {
    /// Copies the sculpted prototypes into the near field and sets the far belt turning.
    static func build(in near: Entity, from space: Entity, layout: SpaceLayout, light: Entity?) {
        var prototypes: [String: Entity] = [:]
        for index in 0..<SpaceLook.rockCount {
            let name = "Asteroid\(index)"
            if let entity = space.findEntity(named: name) {
                // An egg-shaped buffer fitted to the rock's box keeps the Pilot out of it.
                let bounds = entity.visualBounds(relativeTo: entity)
                entity.components.set(RockShapeComponent(center: bounds.center, semiAxes: bounds.extents * 0.5 * 1.05))
                prototypes[name] = entity
                entity.removeFromParent()      // they sit at the origin in the file
            }
        }
        var random = SeededRandom(seed: 2077)
        for (index, rock) in layout.near.enumerated() {
            guard let prototype = prototypes[rock.prototype] else { continue }
            let entity = prototype.clone(recursive: true)
            entity.name = "Rock\(index)"
            var drift = DriftComponent()
            drift.center = rock.center.vector
            drift.wobbleA = normalize(rock.wobbleA.vector)
            drift.wobbleB = normalize(rock.wobbleB.vector)
            drift.wobbleRadius = rock.wobbleRadius
            drift.wobbleSpeed = 2 * .pi / max(rock.wobblePeriod, 1)
            drift.phase = rock.wobblePhase
            drift.spinAxis = normalize(rock.spinAxis.vector)
            drift.spinSpeed = 2 * .pi / max(rock.spinPeriod, 1)
            entity.position = drift.wobblePosition
            entity.scale = SIMD3(repeating: rock.scale)
            entity.orientation = random.orientation()
            entity.components.set(drift)
            if let light {
                entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: light))
            }
            near.addChild(entity)
        }
        for group in layout.far {
            guard let entity = space.findEntity(named: group.name) else { continue }
            // Its origin is at the viewer, so turning it swings the whole group around you.
            near.addChild(entity, preservingWorldTransform: true)
            var drift = DriftComponent()
            drift.spinAxis = normalize(group.orbitAxis.vector)
            drift.spinSpeed = group.orbitSpeed
            entity.components.set(drift)
            if let rocks = group.rocks {
                // Where each rock sits when the group hasn't turned yet, for the Pilot's collisions.
                entity.components.set(FarRockSetComponent(
                    initialOrientation: entity.orientation,
                    rocks: rocks.filter { $0.count >= 4 }.map { SIMD4<Float>($0[0], $0[1], $0[2], $0[3]) }))
            }
            if let light {
                entity.components.set(ImageBasedLightReceiverComponent(imageBasedLight: light))
            }
        }
        #if DEBUG
        print("AsteroidField: \(layout.near.count) near rocks, \(layout.far.count) far groups")
        #endif
    }
}

enum SpaceSetup {
    /// The Sun: one hard light from the direction painted into the sky, with shadows for
    /// the asteroids (the far objects are unlit and opted out of shadows).
    static func makeSun(toward sunDirection: SIMD3<Float>) -> Entity {
        let sun = DirectionalLight()
        sun.name = "Sun"
        sun.light.intensity = 3400
        sun.light.color = UIColor(red: 1.0, green: 0.98, blue: 0.95, alpha: 1.0)
        sun.shadow = DirectionalLightComponent.Shadow(maximumDistance: 60, depthBias: 2.0)
        sun.position = [0, 1.6, 0]
        sun.look(at: sun.position - sunDirection, from: sun.position, relativeTo: nil)
        return sun
    }

    /// Faint fill light from a small panorama of the painted sky, Saturn and its rings
    /// (rendered by build_space.py). It replaces the system's room-based lighting.
    static func makeSpaceLight() async -> Entity? {
        guard let url = Bundle.main.url(forResource: "SpaceLight", withExtension: "png"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let environment = try? await EnvironmentResource(equirectangular: image) else {
            print("SpaceLight.png is missing; asteroids use the default lighting")
            return nil
        }
        let entity = Entity()
        entity.name = "SpaceLight"
        entity.components.set(ImageBasedLightComponent(source: .single(environment), intensityExponent: 3.0))
        return entity
    }

    /// A sparse haze of tiny sunlit dust grains drifting past, for a sense of depth and motion.
    static func makeDust() -> Entity {
        var dust = ParticleEmitterComponent()
        dust.emitterShape = .box
        dust.birthLocation = .volume
        dust.emitterShapeSize = [40, 24, 40]
        dust.emissionDirection = [0.25, 0.05, 1]
        dust.speed = 0.02
        dust.speedVariation = 0.015
        dust.mainEmitter.birthRate = 90
        dust.mainEmitter.lifeSpan = 45
        dust.mainEmitter.lifeSpanVariation = 10
        dust.mainEmitter.size = 0.005
        dust.mainEmitter.sizeVariation = 0.003
        dust.mainEmitter.color = .constant(.single(UIColor(white: 0.9, alpha: 0.5)))
        dust.mainEmitter.opacityCurve = .gradualFadeInOut
        dust.mainEmitter.blendMode = .additive
        dust.mainEmitter.isLightingEnabled = false
        let entity = Entity()
        entity.name = "SpaceDust"
        entity.position = [0, 1.6, 0]
        entity.components.set(dust)
        return entity
    }

}

/// Small deterministic random source, so the rocks start in the same poses every time.
struct SeededRandom {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> Float {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Float(z >> 40) / Float(1 << 24)
    }

    mutating func orientation() -> simd_quatf {
        let axis = SIMD3<Float>(next() - 0.5, next() - 0.5, next() - 0.5)
        return simd_quatf(angle: next() * 2 * .pi, axis: length(axis) > 0.01 ? normalize(axis) : [0, 1, 0])
    }
}
