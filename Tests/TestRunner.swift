import AppKit

@main
enum TestRunner {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try LyricsTests.run()
                try await SandboxTests.run()
                try await FolderTests.run()
                try await AudioFormatTests.run()
                print("All tests passed")
                exit(0)
            } catch {
                print("Test failed", error)
                exit(1)
            }
        }
        NSApp.run()
    }
}
