import DevKitContract

// Prints the envelope that `devkit --version --json` prints, from the types of the contract alone: the version is the argument.
let version = CommandLine.arguments.dropFirst().first ?? "0.0.0"
let envelope = Envelope(
    tool: ToolIdentity(name: "devkit", version: version),
    command: nil,
    arguments: [],
    status: EnvelopeStatus(exit: ExitContract.success),
    exit: ExitContract.success,
    resultJSON: "{\"version\":\"\(version)\"}",
    text: "\(version)\n",
    error: nil
)
print(EnvelopeEncoder.encode(envelope))
