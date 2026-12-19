import Foundation
@main struct VisitTests {
    static func main() {
        let onDemand = LauncherVisitPolicy(resident: false)
        let resident = LauncherVisitPolicy(resident: true)
        let tests: [(String, Bool)] = [
            ("default launch opens overlay", onDemand.startup(backgroundEvent:false) == .open),
            ("default background/login request exits silently", onDemand.startup(backgroundEvent:true) == .exit),
            ("default does not register Carbon", !onDemand.usesCarbon),
            ("closed overlay releases process", onDemand.mayExitAfterDismissal(windowVisible:false, modalActive:false, inFlight:0)),
            ("quick reopen prevents grace-period exit", !onDemand.mayExitAfterDismissal(windowVisible:true, modalActive:false, inFlight:0)),
            ("confirm/import modal protects the active visit", !onDemand.mayExitAfterDismissal(windowVisible:false, modalActive:true, inFlight:0)),
            ("app open and controlled move-to-Trash completions prevent early exit", !onDemand.mayExitAfterDismissal(windowVisible:false, modalActive:false,inFlight:1)),
            ("explicit resident allows login in background", resident.startup(backgroundEvent:true) == .waitHidden && resident.usesCarbon),
            ("explicit resident stays after dismiss", !resident.mayExitAfterDismissal(windowVisible:false,modalActive:false,inFlight:0)),
        ]
        for (label, clean) in tests {
            guard clean else { FileHandle.standardError.write(Data("FAIL \(label)\n".utf8)); exit(1) }; print("PASS \(label)")
        }
        print("\(tests.count) visit policies passed")
    }
}
