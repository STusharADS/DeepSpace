//
//  SpaceAudio.swift
//  DeepSpace
//
//  Two sounds, synthesized by space_assets/make_audio.py (no recordings):
//   - A quiet, deep, slowly breathing ambience all around you (it turns with the star sky).
//   - Saturn's storms: a roaring hurricane wind that swirls round like a rotating cloud
//     system, with gusts and distant thunder. It comes from Saturn itself (spatial audio),
//     so you hear where Saturn is, and it grows as you fly closer.
//  Space is silent in reality; this is a soundtrack.
//

import RealityKit
import simd

final class SpaceAudio {
    private let saturn: SpaceLayout.Saturn?
    private var storm: Entity?
    private var stormGain: Float = -14

    init(saturn: SpaceLayout.Saturn?) {
        self.saturn = saturn
    }

    func start(far: Entity, near: Entity) async {
        if let ambience = await Self.loop("space_ambience.wav") {
            let entity = Entity()
            entity.name = "Ambience"
            entity.components.set(AmbientAudioComponent(gain: -16))
            far.addChild(entity)
            entity.playAudio(ambience)
        }
        if let saturn, let sound = await Self.loop("saturn_storm.wav") {
            let entity = Entity()
            entity.name = "SaturnStorm"
            entity.position = saturn.center.vector
            entity.components.set(SpatialAudioComponent(gain: Double(stormGain), directivity: .beam(focus: 0),
                                                        distanceAttenuation: .rolloff(factor: 0)))
            near.addChild(entity)
            entity.playAudio(sound)
            storm = entity
        }
        #if DEBUG
        print("SpaceAudio: ambience playing, Saturn's storm \(storm != nil ? "playing" : "missing")")
        #endif
    }

    /// Called every frame by the Pilot with your position in the near scene: the storm is
    /// distant from the asteroid field and roars just above the cloud tops.
    func update(listener spot: SIMD3<Float>, deltaTime dt: Float) {
        guard let saturn, let storm, var audio = storm.components[SpatialAudioComponent.self] else { return }
        let altitude = max(simd_distance(spot, saturn.center.vector) - saturn.radiusEquator, 15)
        let target = min(max(-6 - 9 * log10(altitude / 50), -20), -2)
        stormGain += (target - stormGain) * min(1, dt * 2)
        audio.gain = Double(stormGain)
        storm.components.set(audio)
    }

    private static func loop(_ file: String) async -> AudioFileResource? {
        do {
            return try await AudioFileResource(named: file, configuration: .init(shouldLoop: true, shouldRandomizeStartTime: true))
        } catch {
            print("Couldn't load \(file): \(error)")
            return nil
        }
    }
}
