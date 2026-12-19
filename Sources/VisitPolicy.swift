struct LauncherVisitPolicy {
    enum Startup: Equatable { case open, waitHidden, exit }
    let resident: Bool
    var usesCarbon: Bool { resident }

    func startup(backgroundEvent: Bool) -> Startup {
        guard backgroundEvent else { return .open }
        return resident ? .waitHidden : .exit
    }
    func mayExitAfterDismissal(windowVisible: Bool, modalActive: Bool, inFlight: Int) -> Bool {
        !resident && !windowVisible && !modalActive && inFlight == 0
    }
}
