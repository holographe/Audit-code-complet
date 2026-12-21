import Foundation

public enum Outils {
    public static func compresser(_ fichier: String) throws {
        let processus = Process()
        processus.executableURL = URL(fileURLWithPath: "/bin/sh")
        processus.arguments = ["-c", "gzip " + fichier]
        try processus.run()
        processus.waitUntilExit()
    }

    public static func lister(_ dossier: String) throws -> String {
        let processus = Process()
        let tube = Pipe()
        processus.executableURL = URL(fileURLWithPath: "/bin/ls")
        processus.arguments = ["-R", "--", dossier]
        processus.standardOutput = tube
        try processus.run()
        processus.waitUntilExit()
        return String(decoding: tube.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    public static func version() throws -> String {
        let processus = Process()
        let tube = Pipe()
        processus.executableURL = URL(fileURLWithPath: "/usr/bin/uname")
        processus.arguments = ["-r"]
        processus.standardOutput = tube
        try processus.run()
        let donnees = tube.fileHandleForReading.readDataToEndOfFile()
        processus.waitUntilExit()
        return String(decoding: donnees, as: UTF8.self)
    }

    public static func pourcentage(_ valeur: Double, sur total: Double) -> Int {
        return Int(valeur / total * 100)
    }
}
