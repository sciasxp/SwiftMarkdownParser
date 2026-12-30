# Diagrams

Write Mermaid syntax; [Pele](https://github.com/obsidianmd/pele) 1.13.0 (bundled) draws it in HTML.

````markdown
```mermaid
graph LR
    A[Input] --> B[Process] --> C[Output]
```
````

```mermaid
graph LR
    A[Input] --> B[Process] --> C[Output]
```

Checked types: flowchart, sequence, class, state, ER, gantt, pie, journey, git graph.
SwiftUI shows the source unless you supply a [rich content adapter](SwiftUIRenderer.md#rich-content).

## Configure

```swift
let configuration = MermaidConfiguration(
    assetSource: .bundled,              // or .cdn(version:), .custom(scriptURL:)
    theme: .init(background: "#0d1117", foreground: "#e6edf3", accent: "#0a84ff"),
    fontFamily: "\"Avenir Next\", sans-serif",
    zoom: .auto,                        // .always, .disabled
    messages: .localized(locale: Locale(identifier: "pt-BR"))
)
let options = HTMLRenderOptions(mermaidConfiguration: configuration)
```

| Topic | Behavior |
|---|---|
| `theme` | becomes `--pele-*` CSS variables; colors restyle without redrawing |
| Font change | needs a redraw, labels are measured at draw time |
| Unsafe theme values | ignored |
| `customCSS` | trusted host CSS |
| Links | `http`, `https`, `mailto` only |
| Labels | no HTML labels; source is escaped |

## When a diagram fails

```mermaid
flowchart TD
    D[pele.mount] -->|ok| O[diagram]
    D -->|Pele refuses| M[message + source<br/>report stays ready<br/>rejectedDiagrams + 1]
    D -->|throws or runtime missing| F[report failed: mermaid]
```

See the [readiness report](HTMLRenderer.md#readiness-report). A visible page is `ready` after fonts and two frames
(at most 2 s); a hidden page waits only for fonts.
