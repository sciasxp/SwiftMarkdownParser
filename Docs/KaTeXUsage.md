# Math

| Write | Node |
|---|---|
| `$x^2$` | `AST.InlineMathNode` |
| `$$x^2$$` | `AST.MathBlockNode` |

```swift
let options = HTMLRenderOptions(katexConfiguration: KaTeXConfiguration(
    assetSource: .bundled,      // or .cdn(version:), .custom(baseURL:)
    throwOnError: false,
    errorColor: "#cc0000",
    customCSS: ".math-display { padding: 1em; }"
))
let page = try await HTMLRenderer(options: options).renderDocument(document)
```

`.bundled` inlines KaTeX 0.16.21, CSS and fonts, so the page works offline. `enabled: false` omits it.
SwiftUI shows the source unless you supply a [rich content adapter](SwiftUIRenderer.md#rich-content).
