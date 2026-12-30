# SwiftUI

<img src="images/swiftui.png" width="400" alt="Sample document rendered as SwiftUI">

```swift
struct MarkdownView: View {
    let source: String
    @State private var rendered: AnyView?

    var body: some View {
        ScrollView { rendered }
            .task(id: source) {
                do {
                    let document = try SwiftMarkdownParser().parse(source)
                    rendered = try await SwiftUIRenderer().render(document)
                } catch {
                    rendered = AnyView(Text(error.localizedDescription))
                }
            }
    }
}
```

## Options

```swift
let options = SwiftUIRenderOptions(
    baseURL: URL(string: "https://example.com/docs/"),
    styleConfiguration: .github.darkMode().compact(),
    syntaxHighlightingTheme: .xcode,    // opt-in
    linkHandler: { url in open(url) }   // nil: system default
)
```

| Option | Values |
|---|---|
| Styles | `.github`, `.minimal`, `.academic`, or your `SwiftUIStyleConfiguration` |
| Variants | `.darkMode()`, `.compact()` |
| Highlight themes | `.github`, `.xcode`, `.vsCodeDark` |

## Rich content

Math, Mermaid and raw HTML show their source by default. One adapter replaces them with your views:

```swift
let adapter = SwiftUIRichContentAdapter { request in
    switch request {
    case let .mermaid(node, configuration):
        AnyView(MyMermaidView(source: node.content, configuration: configuration))
    case let .mathBlock(node):
        AnyView(MyMathView(source: node.content))
    case let .image(_, source):
        AnyView(AsyncImage(url: source))
    case .inlineMath, .htmlBlock, .htmlInline:
        nil   // keep the fallback
    }
}
let options = SwiftUIRenderOptions(richContentAdapter: adapter)
```

Image requests arrive only for safe destinations (`http`, `https`, `mailto`, relative, fragment).

## Behavior

| | |
|---|---|
| Atomic | an unsupported node throws `SwiftUIRenderingError` before any view or adapter call |
| Adaptive | tables and label rows reflow by available width and Dynamic Type |
| Localized | fallback labels and VoiceOver in English and Brazilian Portuguese |
| Complete documents only | wrap a single node: `AST.DocumentNode(children: [node])` |

For an HTML-based view on macOS, see [`MarkdownWebView`](HTMLRenderer.md#webview-macos-only).
