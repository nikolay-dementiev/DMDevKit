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

// With a second argument it prints the catalog of a feature CLI whose command has no interpreter (a Swift command).
if CommandLine.arguments.count > 2 {
    let entry = CatalogEntry(name: "build", summary: "Build it", interpreter: nil, help: "Builds.\n")
    print(CommandCatalog.document(tool: ToolIdentity(name: "feature", version: version), entries: [entry]))
} else {
    print(EnvelopeEncoder.encode(envelope))
}
