import Foundation

extension Studio {
    /// Extract a vocal → a new song whose first take is the vocal, on the guide screen, as if the singer had brought it in.
    func startWithVocal(_ file: URL, title: String) {
        perform("Setting up a quiet booth") {
            try await self.newGuidedSong(title: title, vibe: "", genre: .lofi, source: .file)
            self.busy = "Bringing in your vocal"
            try await self.importFile(file, backing: false)
        }
    }
}
