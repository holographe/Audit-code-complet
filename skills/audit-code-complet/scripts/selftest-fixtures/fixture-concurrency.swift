// Contrôle « racy-shared-mutation » : mutation d'un état capturé dans une fermeture réellement concurrente.
func positifs() {
    var total = 0
    DispatchQueue.concurrentPerform(iterations: 100) { _ in
        total += 1                                        // expect: racy-shared-mutation
    }
    var results: [Int] = []
    DispatchQueue.global().async {
        results.append(1)                                 // expect: racy-shared-mutation
    }
    Task.detached {
        counter.value += 1                                // expect: racy-shared-mutation
    }
    DispatchQueue.global(qos: .background).async { [weak self] in
        self?.pending -= 1                                // expect: racy-shared-mutation
    }
}

func negatifs() {
    var total = 0
    total += 1
    DispatchQueue.concurrentPerform(iterations: 100) { index in
        var local = 0
        local += index
        _ = local
    }
    DispatchQueue.concurrentPerform(iterations: 100) { _ in
        lock.lock()
        total += 1
        lock.unlock()
    }
    DispatchQueue.main.async {
        total += 1
    }
    queue.async {
        items.append(1)
    }
    DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
        total += 1
    }
    DispatchQueue.global().async {
        _ = 1
    }
}
