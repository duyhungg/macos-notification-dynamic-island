@testable import DynamicNotiCore
import Foundation
import Testing

/// Simulates how each Mac generation's SMC answers fan-control writes.
private final class FakeSMC: SMCKeyAccess {
    var values: [String: Double]
    /// Mode writes are ignored until this many attempts after `Ftst` = 1 (M3/M4). `nil` means never locked.
    var attemptsUntilUnlock: Int?
    var rejectsTargets = false

    init(_ values: [String: Double], attemptsUntilUnlock: Int? = nil) {
        self.values = values
        self.attemptsUntilUnlock = attemptsUntilUnlock
    }

    func hasKey(_ key: String) -> Bool { values[key] != nil }
    func readDouble(key: String) -> Double? { values[key] }

    func writeDouble(key: String, value: Double) -> Bool {
        guard values[key] != nil else { return false }
        if key.hasSuffix("Tg"), rejectsTargets { return false }
        if key.lowercased().hasSuffix("md"), value == 1, let remaining = attemptsUntilUnlock {
            guard values["Ftst"] == 1 else { return false }
            if remaining > 0 {
                attemptsUntilUnlock = remaining - 1
                return false
            }
        }
        values[key] = value
        return true
    }

    static func appleSilicon(modeKey: String, fans: Int = 2, ftst: Bool, mode: Double = 3, attemptsUntilUnlock: Int? = nil) -> FakeSMC {
        var values: [String: Double] = ["FNum": Double(fans)]
        for idx in 0..<fans {
            values["F\(idx)Ac"] = 0
            values["F\(idx)Mn"] = 2317
            values["F\(idx)Mx"] = 7826
            values["F\(idx)Tg"] = 0
            values["F\(idx)\(modeKey)"] = mode
        }
        if ftst { values["Ftst"] = 0 }
        return FakeSMC(values, attemptsUntilUnlock: attemptsUntilUnlock)
    }
}

private extension Result where Failure == FanControlFailure {
    var failure: FanControlFailure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}

@Suite("Fan control per Mac generation")
struct FanHardwareControllerTests {
    private func controller(_ smc: FakeSMC) -> FanHardwareController {
        FanHardwareController(smc: smc, sleep: { _ in })
    }

    @Test("M5 uses the lowercase mode key and has no Ftst")
    func controlsM5() {
        let smc = FakeSMC.appleSilicon(modeKey: "md", ftst: false)
        let fans = controller(smc)
        #expect(fans.apply(unlockTimeout: 10) { _ in 4000 }.failure == nil)
        #expect(smc.values["F0md"] == 1 && smc.values["F1md"] == 1)
        #expect(smc.values["F0Tg"] == 4000 && smc.values["F1Tg"] == 4000)

        #expect(fans.setAuto().failure == nil)
        #expect(smc.values["F0md"] == 0 && smc.values["F1md"] == 0)
    }

    @Test("M1 accepts manual mode directly without touching Ftst")
    func controlsM1() {
        let smc = FakeSMC.appleSilicon(modeKey: "Md", ftst: true, mode: 0)
        #expect(controller(smc).apply(unlockTimeout: 10) { $0.maxRPM }.failure == nil)
        #expect(smc.values["F0Md"] == 1 && smc.values["F0Tg"] == 7826)
        #expect(smc.values["Ftst"] == 0)
    }

    @Test("M4 waits for the Ftst unlock, then releases it on Auto")
    func controlsM4() {
        let smc = FakeSMC.appleSilicon(modeKey: "Md", ftst: true, attemptsUntilUnlock: 24)
        let fans = controller(smc)
        #expect(fans.apply(unlockTimeout: 10) { _ in 5000 }.failure == nil)
        #expect(smc.values["Ftst"] == 1 && smc.values["F1Tg"] == 5000)

        #expect(fans.setAuto().failure == nil)
        #expect(smc.values["F0Md"] == 0 && smc.values["Ftst"] == 0)
    }

    @Test("Never reports success when the SMC keeps the fans locked")
    func reportsRejectedControl() {
        let locked = FakeSMC.appleSilicon(modeKey: "Md", ftst: true, attemptsUntilUnlock: 10_000)
        #expect(controller(locked).apply(unlockTimeout: 3) { _ in 5000 }.failure == .manualModeRejected)

        // Unknown future chip: the mode key was renamed again
        let renamed = FakeSMC.appleSilicon(modeKey: "Mo", ftst: false)
        #expect(controller(renamed).apply(unlockTimeout: 3) { _ in 5000 }.failure == .manualModeRejected)
        #expect(renamed.values["F0Tg"] == 0)

        let noTarget = FakeSMC.appleSilicon(modeKey: "md", ftst: false)
        noTarget.rejectsTargets = true
        #expect(controller(noTarget).apply(unlockTimeout: 3) { _ in 5000 }.failure == .targetRejected)
    }

    @Test("Fanless MacBook Air reports that it has no fans")
    func reportsFanlessMac() {
        #expect(controller(FakeSMC(["FNum": 0])).apply(unlockTimeout: 3) { _ in 5000 }.failure == .noFans)
        #expect(controller(FakeSMC([:])).setAuto().failure == .noFans)
    }

    @Test("Controls one fan on request and clamps to its limits")
    func controlsSingleFan() {
        let smc = FakeSMC.appleSilicon(modeKey: "md", ftst: false)
        #expect(controller(smc).apply(fanIndex: 1, unlockTimeout: 3) { _ in 99_000 }.failure == nil)
        #expect(smc.values["F0md"] == 3 && smc.values["F1md"] == 1)
        #expect(smc.values["F1Tg"] == 7826)
    }

    @Test("Intel Macs without a mode key use the FS! bitmask")
    func controlsIntel() {
        let smc = FakeSMC(["FNum": 2, "F0Mn": 1200, "F0Mx": 6000, "F0Tg": 0, "F1Mn": 1200, "F1Mx": 6000, "F1Tg": 0, "FS! ": 0])
        let fans = controller(smc)
        #expect(fans.apply(unlockTimeout: 3) { _ in 3000 }.failure == nil)
        #expect(smc.values["FS! "] == 3 && smc.values["F1Tg"] == 3000)
        #expect(fans.setAuto().failure == nil)
        #expect(smc.values["FS! "] == 0)
    }
}
