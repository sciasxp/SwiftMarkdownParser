# Syntax highlighting

| Language | Identifiers (case-insensitive) |
|---|---|
| Swift | `swift` |
| Kotlin | `kotlin`, `kt` |
| JavaScript | `javascript`, `js`, `jsx` |
| TypeScript | `typescript`, `ts`, `tsx` |
| Python | `python`, `py` |
| Bash | `bash`, `sh`, `shell`, `zsh` |

```mermaid
flowchart LR
    C[code + language] --> H[SyntaxHighlighter]
    H -->|tokens| R[HTML spans or SwiftUI colors]
    H -->|nil: unsupported or failed| P[plain source]
```

Off by default in both outputs.

## SwiftUI: pick a theme

```swift
let options = SwiftUIRenderOptions(syntaxHighlightingTheme: .xcode)  // .github, .vsCodeDark
```

## HTML: enable, then style the classes

```swift
let options = HTMLRenderOptions(
    styleConfiguration: HTMLStyleConfiguration(
        syntaxHighlighting: .init(enabled: true, cssPrefix: "tok-")  // default "language-"
    )
)
```

```css
.tok-keyword { color: #ab2e8c; }
.tok-string  { color: #c41a17; }
.tok-comment { color: #008500; }
```

HTML applies no theme colors by itself. Token class names follow `SyntaxTokenType` in
[`SyntaxHighlighting.swift`](../Sources/SwiftMarkdownParser/SyntaxHighlighting.swift).

## Use the tokens yourself

```swift
let highlighter = SyntaxHighlighter()   // actor with a bounded LRU cache
let languages = await highlighter.supportedLanguages

for token in await highlighter.highlight("const x = 42;", language: "js") ?? [] {
    print(token.tokenType, token.content)
}
```
