// Contrôle « pipe-wait-order » : attente de fin de processus avant lecture du pipe.
func mauvais() throws {
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    process.waitUntilExit()                            // expect: pipe-wait-order
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    _ = data
}

func bon() throws {
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    _ = data
}
