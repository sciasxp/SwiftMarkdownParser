# HTML

```swift
let renderer = HTMLRenderer()

let fragment = try await renderer.renderFragment(document)     // embeddable
let page = try await renderer.renderDocument(                  // full <html>
    document,
    metadata: HTMLDocumentMetadata(title: "Hello", language: "en")
)
```

Runtimes and CSS are added only when the document uses the feature, and only once.

## Options

```swift
let options = HTMLRenderOptions(
    baseURL: URL(string: "https://example.com/docs/"),
    sanitizeHTML: true,
    includeDefaultStyles: false,   // bring your own CSS
    styleConfiguration: HTMLStyleConfiguration(
        cssClasses: [.heading: "title"],
        includeSourcePositions: true,   // data-source-line / -column
        syntaxHighlighting: .init(enabled: true)
    ),
    mermaidConfiguration: MermaidConfiguration(assetSource: .bundled),
    katexConfiguration: KaTeXConfiguration(assetSource: .bundled)
)
```

`customAttributes: [ASTNodeType: [String: String]]` adds attributes per node type.

| Runtime `assetSource` | Result |
|---|---|
| `.cdn(version:)` (default) | small page, needs network |
| `.bundled` | inlined, works offline |
| `.custom(...)` | your validated HTTPS or file URL |

## Run only the shell's scripts

```swift
let options = HTMLRenderOptions(
    mermaidConfiguration: MermaidConfiguration(assetSource: .bundled),
    katexConfiguration: KaTeXConfiguration(assetSource: .bundled),
    scriptPolicy: .shellScriptsOnly
)
```

Writes a CSP that allows the renderer's and host's scripts by hash. Scripts in the Markdown's raw HTML do not run.
Needs `.bundled` runtimes and `renderDocument`.

## Host styles, scripts and regions

```swift
let assembly = HTMLDocumentAssembly(
    metadata: HTMLDocumentMetadata(title: "Preview"),
    styles: [css],        // trusted
    scripts: [js],        // trusted
    regions: [HTMLDocumentRegion(
        id: "section-1",
        startMarker: "<section-start></section-start>",
        endMarker: "<section-end></section-end>"
    )]
)
let page = try await renderer.renderDocument(document, assembly: assembly)
```

## Readiness report

```mermaid
sequenceDiagram
    participant Page
    participant Host
    Page->>Page: load runtimes, draw
    Page->>Host: swift-markdown-runtime event + markdownRuntime message
```

| Field (version 1) | Meaning |
|---|---|
| `status` | `ready` or `failed` |
| `requiredFeatures` | what the document needed |
| `failedFeatures` | what could not start |
| `rejectedDiagrams` | diagrams refused; does not fail the report. Missing means 0 |
| `detail` | optional diagnostic |

Reject unknown version numbers.

## WebView (macOS only)

```swift
MarkdownWebView(document: document, options: options,
                metadata: HTMLDocumentMetadata(title: "Preview"))
```

`onRender` succeeds after the runtimes are ready, not just after navigation. On iOS, load the HTML in your own web view.

## Errors (`HTMLRenderingError`)

`unsupportedNodeType`, `bundledAssetUnavailable`, `invalidAssetURL`, `browserConfigurationEncodingFailed`,
`invalidDocumentRegion`, `scriptPolicyRequiresBundledAsset`, `scriptPolicyRequiresDocument`.
