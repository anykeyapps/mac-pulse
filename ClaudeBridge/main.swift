import Foundation
import PulseSources

let profile = ClaudeProfile()
if CommandLine.arguments.dropFirst().first == "--disconnect" {
    try profile.disable()
} else {
    signal(SIGPIPE, SIG_IGN)
    let input = FileHandle.standardInput.readDataToEndOfFile()
    profile.forward(input)
}
