/// Takes the help of a command out of its script: the comment block at the top.
public enum HelpExtractor {
    /// The lines of the leading `#` block after the shebang, with the `# ` taken off each one. A line that is only `#` is an
    /// empty line. The block ends at the first line that does not start with `#`. Each line ends with a newline.
    public static func text(fromScript script: String) -> String {
        var lines = script.split(separator: "\n", omittingEmptySubsequences: false)[...]
        if lines.first?.hasPrefix("#!") == true {
            lines = lines.dropFirst()
        }
        var help = ""
        for line in lines {
            guard line.hasPrefix("#") else { break }
            var body = line.dropFirst()
            if body.hasPrefix(" ") {
                body = body.dropFirst()
            }
            help += body + "\n"
        }
        return help
    }
}
