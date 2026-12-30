import Foundation

// Run each phase as a separate process, using a standalone test binary.
@main struct RememberChecks {
    @MainActor static func main() throws {
        let config = ModelConfiguration(address:"https://fixture.invalid/v1", model:"mock", jsonMode:false)
        let marker = "FAKE_TEST_KEY"
        switch CommandLine.arguments.last {
        case "write":
            try ModelStore.save(config, typed:marker)
        case "read":
            precondition(ModelStore.saved == config && ModelStore.remembered)
            let client = try ModelStore.automaticClient(config)
            precondition(client.key == marker)
            precondition((try? ModelStore.automaticClient(.deepSeek)) == nil)
            try ModelStore.save(config,typed:"")
        case "clear":
            try ModelStore.clear()
            precondition(!ModelStore.remembered && ModelStore.saved == nil)
        default: exit(2)
        }
        print("Passed",CommandLine.arguments.last!)
    }
}
