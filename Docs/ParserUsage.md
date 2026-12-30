# Parser and AST

```swift
import SwiftMarkdownParser

let document = try SwiftMarkdownParser().parse("# Hello **World**")
```

`parse` is synchronous. The dialect is fixed: CommonMark 0.30, GFM, math, Mermaid.

## The tree

```mermaid
flowchart TD
    D[DocumentNode] --> H[HeadingNode] --> T1[TextNode]
    D --> P[ParagraphNode] --> S[StrongEmphasisNode] --> T2[TextNode]
    D --> L[ListNode] --> I[ListItemNode]
```

| Group | Nodes (all under `AST`) |
|---|---|
| Blocks | `Heading`, `Paragraph`, `BlockQuote`, `List`, `ListItem`, `CodeBlock`, `ThematicBreak`, `HTMLBlock` |
| Inline | `Text`, `Emphasis`, `StrongEmphasis`, `Link`, `Image`, `CodeSpan`, `Autolink`, `LineBreak`, `SoftBreak`, `HTMLInline` |
| GFM | `GFMTable`, `GFMTableRow`, `GFMTableCell`, `GFMTaskListItem`, `Strikethrough`, `FootnoteReference`, `FootnoteDefinition` |
| Rich | `InlineMath`, `MathBlock`, `MermaidDiagram` |

Each type name ends in `Node`. Nodes may carry a `SourceLocation`: 1-based line and column, 0-based offset, exclusive end.

## Read

```swift
for visit in document.depthFirst() {   // lazy preorder, root included
    if let link = visit.node as? AST.LinkNode {
        print(link.url, visit.depth)   // also: ancestors, parent, path
    }
}
```

Plain text of inline content: `AST.GFMTableCellNode.extractPlainText(from: node.children)`.

## Rewrite

```swift
let rewritten = try document.rewriting { visit in
    guard let link = visit.node as? AST.LinkNode else { return .keep }
    return .replace(AST.LinkNode(
        url: "https://new.example",
        title: link.title,
        children: link.children,
        sourceLocation: link.sourceLocation
    ))
}
```

One immutable bottom-up pass: `.keep`, `.remove`, `.replace`, `.replaceMany`. Replacements are not revisited.
Invalid table structure throws `ASTRewriteError`. Custom containers adopt `ASTRewritableNode`.

## Limits and errors

```swift
let parser = SwiftMarkdownParser(resourceLimits: .init(
    maximumSourceLength: 2_000_000,
    maximumNestingDepth: 100,
    maximumWork: 25_000_000
))
```

Limits are deterministic (no wall-clock time). `parse` throws `MarkdownParsingError`:

| Case | Meaning |
|---|---|
| `sourceTooLarge` | source over `maximumSourceLength` |
| `resourceLimitExceeded` | nesting or work over its limit |
| `internalInvariant` | parser bug, please report |
