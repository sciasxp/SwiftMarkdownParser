import CryptoKit
import Foundation

/// Which scripts a complete HTML document may run.
public enum HTMLScriptPolicy: Sendable, Equatable {
    /// No Content-Security-Policy: every script in the document runs, the Markdown's raw HTML included.
    case unrestricted
    /// A Content-Security-Policy allows, by hash, only the inline scripts the document shell writes: the
    /// runtimes, the bootstrap and the host's scripts. A script or an event handler in the Markdown's raw HTML
    /// does not run, while the rest of that HTML still shows. Requires bundled runtimes and a complete
    /// document (`renderDocument`), whose head carries the policy.
    case shellScriptsOnly
}

/// Writes the `.shellScriptsOnly` policy for the scripts of the shell's own fragments.
enum HTMLScriptPolicyHeader {
    /// The `<meta>` element for the options' policy, allowing every inline script in `shellFragments`. Only
    /// fragments the shell writes may be passed: a script in the Markdown's body must never be hashed. Throws
    /// when an enabled runtime is not bundled, since the policy allows no remote script.
    static func meta(_ options: HTMLRenderOptions, _ shellFragments: [String]) throws -> String {
        guard options.scriptPolicy == .shellScriptsOnly else { return "" }
        if options.mermaidConfiguration.enabled, options.mermaidConfiguration.assetSource != .bundled {
            throw HTMLRenderingError.scriptPolicyRequiresBundledAsset(feature: "Pele")
        }
        if options.katexConfiguration.enabled, options.katexConfiguration.assetSource != .bundled {
            throw HTMLRenderingError.scriptPolicyRequiresBundledAsset(feature: "KaTeX")
        }
        var hashes: [String] = []
        for fragment in shellFragments {
            for match in fragment.matches(of: #/<script>([\s\S]*?)</script>/#) {
                let hash = "'sha256-\(sha256(of: String(match.output.1)))'"
                if hashes.contains(hash) == false { hashes.append(hash) }
            }
        }
        let scriptSources = hashes.isEmpty ? "'none'" : hashes.joined(separator: " ")
        let content = "script-src \(scriptSources); object-src 'none'; base-uri 'none'"
        return "<meta http-equiv=\"Content-Security-Policy\" content=\"\(content)\">"
    }

    /// A browser hashes the script's text after the HTML parser normalizes its line endings.
    private static func sha256(of script: String) -> String {
        let text = script
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return Data(SHA256.hash(data: Data(text.utf8))).base64EncodedString()
    }
}
