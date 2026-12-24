extension SceneVolume {
    /// Another kind in the same box. Smoke and fire keep their emitters, obstacles, frames and cells.
    public func changed(to kind: Kind) -> SceneVolume {
        guard kind != self.kind else { return self }
        guard var settings = simulation, kind != .fog else { return SceneVolume(kind: kind, size: size) }
        let fresh = GasSettings(for: kind)
        (settings.buoyancy, settings.fade, settings.cooling, settings.burn, settings.swirl, settings.turbulence) =
            (fresh.buoyancy, fresh.fade, fresh.cooling, fresh.burn, fresh.swirl, fresh.turbulence)
        for index in settings.emitters.indices {
            let fresh = GasEmitter(objectID: settings.emitters[index].objectID, for: kind)
            settings.emitters[index].smoke = fresh.smoke
            settings.emitters[index].heat = fresh.heat
            settings.emitters[index].fuel = fresh.fuel
        }
        return SceneVolume(kind: kind, size: size, simulation: settings)
    }
}
