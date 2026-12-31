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

## HTML: enable, then override the classes you want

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

Each token is `<span class="<cssPrefix><token type>">`. Token class names follow `SyntaxTokenType` in
[`SyntaxHighlighting.swift`](../Sources/SwiftMarkdownParser/SyntaxHighlighting.swift).

`renderDocument` with `includeDefaultStyles` (the default) colors those spans for any `cssPrefix`, following
`prefers-color-scheme`. The palette is one for all languages: the GitHub colors in light mode and the VS Code
Dark colors in dark mode. `identifier`, `punctuation` and `plain` keep the code block's text color.

Your rules in `HTMLDocumentAssembly.styles` win: a single-class rule such as the ones above replaces the default
color in both modes, so add your own `@media (prefers-color-scheme: dark)` block if the two need to differ.
`renderFragment` and `includeDefaultStyles: false` emit no colors.

## Use the tokens yourself

```swift
let highlighter = SyntaxHighlighter()   // actor with a bounded LRU cache
let languages = await highlighter.supportedLanguages

for token in await highlighter.highlight("const x = 42;", language: "js") ?? [] {
    print(token.tokenType, token.content)
}
```
