# SwiftMarkdownParser

[![CI](https://github.com/sciasxp/SwiftMarkdownParser/actions/workflows/ci.yml/badge.svg)](https://github.com/sciasxp/SwiftMarkdownParser/actions/workflows/ci.yml)
[![Swift 6.4+](https://img.shields.io/badge/Swift-6.4+-orange.svg)](https://swift.org)
[![iOS 17+ | macOS 14+](https://img.shields.io/badge/iOS_17+_%7C_macOS_14+-blue.svg)](https://developer.apple.com)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

Pure Swift Markdown parser: CommonMark 0.30, GFM, math and Mermaid. HTML and SwiftUI output, no dependencies.

| HTML (`HTMLRenderer`) | Native (`SwiftUIRenderer`) |
|:---:|:---:|
| <img src="Docs/images/html.png" width="400" alt="Sample document rendered as HTML"> | <img src="Docs/images/swiftui.png" width="400" alt="Same document rendered as SwiftUI"> |

Math and diagrams are drawn in HTML. SwiftUI shows their source unless you supply a [rich content adapter](Docs/SwiftUIRenderer.md#rich-content).

```mermaid
flowchart LR
    S[Markdown] -->|parse| D[DocumentNode]
    D --> T[depthFirst / rewriting]
    D --> H[HTMLRenderer] --> HS[HTML String]
    D --> U[SwiftUIRenderer] --> V[AnyView]
```

## Install

```swift
.package(url: "https://github.com/sciasxp/SwiftMarkdownParser.git", from: "1.0.0")
```

Requires Swift 6.4+ (Xcode 27 beta or a compatible toolchain).

## Use

```swift
import SwiftMarkdownParser

let document = try SwiftMarkdownParser().parse("# Hello **World**")

let html = try await HTMLRenderer().renderFragment(document)
let view = try await SwiftUIRenderer().render(document)   // on MainActor
```

## Guides

| Guide | For |
|---|---|
| [Parser and AST](Docs/ParserUsage.md) | nodes, traversal, rewriting, limits |
| [HTML](Docs/HTMLRenderer.md) | pages, styles, security, WebView |
| [SwiftUI](Docs/SwiftUIRenderer.md) | native views, styles, adapters |
| [Syntax highlighting](Docs/SyntaxHighlighting.md) | languages and themes |
| [Diagrams](Docs/MermaidUsage.md) | Mermaid syntax drawn by Pele |
| [Math](Docs/KaTeXUsage.md) | KaTeX |
| [Architecture](Docs/Architecture.md) | how it is built |
| [Contributing](CONTRIBUTING.md) | how to change it |

## Known limitations

Not fully CommonMark conformant:

| Input | Behavior |
|---|---|
| `[a](/u "title")` | stays literal text |
| `[föo]` referenced as `[f&ouml;o]` | does not match |
| `<!-- comment -->` | not recognized as HTML; shown as text |
| `\` escapes in inline link destinations, titles, info strings | not processed |
| Reference labels containing `\]` (spec example 194) | label is kept raw |

## License

[MIT](LICENSE)
