import Foundation

public final class Compteur {
    public private(set) var valeur = 0
    private let verrou = NSLock()
    private var protege = 0
    public init() {}

    public func compter(_ n: Int) {
        DispatchQueue.concurrentPerform(iterations: n) { _ in
            self.valeur += 1
        }
    }

    public func compterSur(_ n: Int) -> Int {
        DispatchQueue.concurrentPerform(iterations: n) { _ in
            verrou.lock()
            protege += 1
            verrou.unlock()
        }
        return protege
    }

    public func rafraichir(_ action: () -> Void) {
        DispatchQueue.main.sync { action() }
    }
}

public final class Horloge {
    private var minuterie: Timer?
    public private(set) var battements = 0
    public init() {}

    public func demarrer() {
        minuterie = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            self.battements += 1
        }
    }
}

public final class Vigie {
    private var minuterie: Timer?
    public private(set) var tours = 0
    public init() {}

    public func demarrer() {
        minuterie = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.tours += 1
        }
    }

    deinit { minuterie?.invalidate() }
}
