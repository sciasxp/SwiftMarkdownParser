# Architecture

Every public operation takes or returns a **complete** document. Renderers never see Markdown source.

```mermaid
flowchart TD
    S[Markdown source] --> B
    subgraph P[SwiftMarkdownParser.parse]
        B[Tokenizer + Block Phase] --> I[Inline Phase] --> X[Validator]
    end
    X --> D[AST.DocumentNode]
    D --> A[depthFirst / rewriting]
    D --> H[HTMLRenderer]
    D --> U[SwiftUIRenderer]
    H --> W[MarkdownWebView, macOS]
    SH[SyntaxHighlighter] -.-> H
    SH -.-> U
```

## HTML output

```mermaid
flowchart LR
    D[Document] --> R[Body render] --> Q[Discovered needs:<br/>diagrams, KaTeX,<br/>footnotes, tasks]
    Q --> A[BrowserDocumentAssembler] --> O[Fragment or page]
    O --> E[one readiness report]
```

## SwiftUI output

```mermaid
flowchart LR
    D[Document] --> P[NativeDocumentProjection<br/>validate + plan]
    P -->|fails| T[throws, no side effects]
    P -->|ok| M[NativeViewMaterializer<br/>identity] --> L[NativeAdaptivePresentation] --> V[AnyView]
    R[NativeRichContentProjection<br/>host adapter] --> M
    S[NativePresentationStyle] --> L
```

## Rules for changes

| To change | Do it here |
|---|---|
| Markdown meaning | Document construction. Block structure and link reference definitions in the Block Phase; inline meaning only in the Inline Phase (ADR 0016) |
| Character references | `CharacterReference` only. Tokens keep source text; never decode code or math |
| Scans and transforms | `depthFirst()` and one `rewriting(_:)` pass, no custom walkers |
| Link and image safety | `MarkdownDestination` only (ADR 0015) |
| Line endings and positions | `MarkdownSourceText` (ADR 0014) |
| Output behavior | Inside its own renderer; no shared renderer interface |
| Highlighting language | New internal `*SyntaxEngine` plus tests; no caller-registered engines |
| Browser behavior | Discover during body render, assemble centrally, test readiness and failure |
| Native node | `NativeDocumentProjection`, never mixed with materialization or adapters |
| Native tables | `NativeDocumentProjection.Table`; presentation never reads AST header flags |
| Native rich content | Extend `SwiftUIRichContentRequest` and its fallback together |
| Native text | `NativePresentationSemantics.Message` + string catalog |
| Native label/content layout | Role metrics in `NativePresentationStyle`, passed to `NativeAdaptiveLabelContent` |
| Native identity and `AnyView` | `NativeViewMaterializer` |

## Layout

```text
Sources/SwiftMarkdownParser/
├── Parsing/                  public parse seam, link references
├── Tokenizer, BlockParser, InlinePhase, InlineParser, CharacterReference*
├── AST, ASTTraversal, ASTRewriter
├── MarkdownDestination       destination policy
├── Rendering/HTML/           HTML, browser assets, WebView
├── Rendering/SwiftUI/        native output
├── Syntax*, *SyntaxEngine    highlighting
└── Resources/                Pele, KaTeX, string catalog
```

Decision records: [`adr/`](adr/). Domain terms: [`CONTEXT.md`](../CONTEXT.md).
