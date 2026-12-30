import Foundation
@main struct SessionChecks {
    @MainActor static func main() throws {
        let defaults = UserDefaults.standard
        let config = ModelConfiguration.deepSeek
        defaults.register(defaults:["cloudRecognition.v1": try JSONEncoder().encode(config)])
        let original = defaults.data(forKey:"cloudRecognition.v1")
        do {
            _ = try ModelStore.automaticClient(config)
            preconditionFailure("Expected re-entry for an older build")
        } catch ModelProblem.missingKey {}
        try ModelStore.useOnce(config, typed:"  FAKE_TEST_KEY ")
        let resumed = try ModelStore.automaticClient(config)
        precondition(resumed.key == "FAKE_TEST_KEY")
        var other = config
        other.address = "https://example.invalid/v1"
        do {
            _ = try ModelStore.automaticClient(other)
            preconditionFailure("Session key leaked to another endpoint")
        } catch ModelProblem.missingKey {}
        try ModelStore.clear()
        precondition(!ModelStore.temporary && defaults.data(forKey:"cloudRecognition.v1") == original)
        precondition((try? ModelStore.automaticClient(config)) == nil)
        print("Session reuse, endpoint isolation, cleanup and legacy configuration passed")
    }
}
