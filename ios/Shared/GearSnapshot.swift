import Foundation

/// Shared gear readout model. Compiled into BOTH the Runner app (for PiP) and
/// the TrainerActivity extension (for the Live Activity), so the two surfaces
/// always agree on field semantics.
struct GearSnapshot {
    let gear: Int
    let maxGear: Int
    let mode: String          // "sim" | "erg"
    let powerW: Int?
    let cadenceRpm: Int?
    let ergTargetW: Int?
    let gearRatio: Double
    let showPower: Bool
    let showCadence: Bool
    let showErgTarget: Bool
    let showGearRatio: Bool
    let showControls: Bool
    let frontShiftEnabled: Bool
    /// The chainring in use, counted from 1 at the smallest.
    let frontPosition: Int
    /// Zone mode: "off" | "watching" | "paused" | "standby" | "enforcing" | "grace".
    var zonePhase: String = "off"
    /// "floor" | "ceiling" while Zone mode holds a limit, else empty.
    var zoneEdge: String = ""
    /// Seconds until Zone mode hands back (enforcing) or may step in (grace).
    var zoneRemainingS: Int = 0
    /// Localised on the Dart side: "ZONE", "Back to SIM".
    var zoneLabel: String = "ZONE"
    var zoneBackLabel: String = "Back to SIM"
    /// The ERG target in % FTP while the rider sets ERG in percent; nil in watts.
    var ergTargetPct: Int? = nil
    /// The gear as on the rider's bike, chainring × cog ("50×17"), while the
    /// gears are the ones "Like my bike" made; empty otherwise.
    var bikeGear: String = ""
    /// W/kg on the overlay: the rider switched it on.
    var showWattsPerKg: Bool = false
    /// The power over the rider weight, to one decimal; nil without power.
    var wattsPerKg: Double? = nil

    /// "2.8 W/kg", while W/kg is on and there is power.
    var wattsPerKgText: String? {
        guard showWattsPerKg, let v = wattsPerKg else { return nil }
        return String(format: "%.1f W/kg", v)
    }

    var isErg: Bool { mode == "erg" }

    /// Zone mode is on: the pill reads ZONE instead of SIM / ERG.
    var zoneActive: Bool { zonePhase != "off" }

    /// Zone mode holds a limit in ERG and counts down to the hand-back.
    var zoneEnforcing: Bool { zonePhase == "enforcing" }

    /// The pill's word: ZONE while Zone mode is on, else SIM / ERG.
    var pillText: String { zoneActive ? zoneLabel : mode.uppercased() }

    /// SF Symbol for the way to go while Zone mode holds a limit.
    var zoneArrowSymbol: String? {
        guard zoneEnforcing else { return nil }
        return zoneEdge == "ceiling" ? "arrow.down" : "arrow.up"
    }

    /// "0:24", the time left of the hold.
    var zoneCountdownText: String {
        let s = max(0, zoneRemainingS)
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Head-unit-style `front×rear` position notation used when the virtual
    /// front derailleur is on (the small ring is 1, e.g. `2×14`).
    private var positionGear: String { "\(max(1, frontPosition))×\(gear)" }

    /// Big primary value: target watts in ERG, gear in SIM.
    var primaryText: String {
        if isErg, let pct = ergTargetPct { return "\(pct) %" }
        if isErg { return ergTargetW.map { "\($0) W" } ?? "-- W" }
        if !bikeGear.isEmpty { return bikeGear }
        if frontShiftEnabled { return positionGear }
        return "\(gear)/\(maxGear)"
    }

    var compactTrailing: String {
        if isErg, let pct = ergTargetPct { return "\(pct)%" }
        if isErg { return ergTargetW.map { "\($0)W" } ?? "--W" }
        if !bikeGear.isEmpty { return bikeGear }
        if frontShiftEnabled { return positionGear }
        return "\(gear)/\(maxGear)"
    }

    var minimalText: String {
        if isErg, let pct = ergTargetPct { return "\(pct)%" }
        if isErg { return ergTargetW.map { "\($0)" } ?? "--" }
        if frontShiftEnabled { return positionGear }
        return "\(gear)"
    }

    /// Cheap change-detection key so the PiP pump can skip identical frames.
    var contentHash: Int {
        var h = Hasher()
        h.combine(gear); h.combine(maxGear); h.combine(mode)
        h.combine(powerW); h.combine(cadenceRpm); h.combine(ergTargetW); h.combine(ergTargetPct)
        h.combine(gearRatio); h.combine(showPower); h.combine(showCadence)
        h.combine(showErgTarget); h.combine(showGearRatio); h.combine(showControls)
        h.combine(frontShiftEnabled); h.combine(frontPosition)
        h.combine(zonePhase); h.combine(zoneEdge); h.combine(zoneRemainingS)
        h.combine(bikeGear)
        h.combine(showWattsPerKg); h.combine(wattsPerKg)
        return h.finalize()
    }
}

extension Double {
    /// Self unless negative (the Dart side's "none").
    var flatMapNonNegative: Double? { self >= 0 ? self : nil }
}

extension GearSnapshot {
    /// Parse the map sent over `bike_control/pip_ios` — the same shape produced
    /// by `overlayStateToActivityMap` on the Dart side. Missing keys fall back
    /// to safe defaults so a malformed message can never crash the renderer.
    static func fromMap(_ m: [String: Any]) -> GearSnapshot {
        func optInt(_ key: String) -> Int? { m[key] as? Int }
        var snapshot = GearSnapshot(
            gear: m["gear"] as? Int ?? 0,
            maxGear: m["maxGear"] as? Int ?? 0,
            mode: m["mode"] as? String ?? "sim",
            powerW: optInt("powerW"),
            cadenceRpm: optInt("cadenceRpm"),
            ergTargetW: optInt("ergTargetW"),
            gearRatio: m["gearRatio"] as? Double ?? 1.0,
            showPower: m["showPower"] as? Bool ?? false,
            showCadence: m["showCadence"] as? Bool ?? false,
            showErgTarget: m["showErgTarget"] as? Bool ?? false,
            showGearRatio: m["showGearRatio"] as? Bool ?? false,
            showControls: m["showControls"] as? Bool ?? false,
            frontShiftEnabled: m["frontShiftEnabled"] as? Bool ?? false,
            frontPosition: m["frontPosition"] as? Int ?? 1
        )
        snapshot.zonePhase = m["zonePhase"] as? String ?? "off"
        snapshot.zoneEdge = m["zoneEdge"] as? String ?? ""
        snapshot.zoneRemainingS = m["zoneRemainingS"] as? Int ?? 0
        snapshot.zoneLabel = m["zoneLabel"] as? String ?? "ZONE"
        snapshot.zoneBackLabel = m["zoneBackLabel"] as? String ?? "Back to SIM"
        snapshot.ergTargetPct = optInt("ergTargetPct").flatMap { $0 >= 0 ? $0 : nil }
        snapshot.bikeGear = m["bikeGear"] as? String ?? ""
        snapshot.showWattsPerKg = m["showWattsPerKg"] as? Bool ?? false
        // -1 = no power yet.
        snapshot.wattsPerKg = (m["wattsPerKg"] as? NSNumber)?.doubleValue.flatMapNonNegative
        return snapshot
    }
}
