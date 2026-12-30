# Contributing

```mermaid
flowchart LR
    F[Fork] --> B[Branch] --> C[Test first] --> P[PR to develop] --> R[CI + review] --> M[main + tag]
```

```bash
swift build
swift test
swift test --filter HTMLRendererTests
```

Needs a Swift 6.4+ toolchain.

## Conventions

| | |
|---|---|
| Branches | `feature/`, `fix/`, `docs/`, `test/`, `refactor/` |
| Style | 4 spaces, 120 columns, explicit access control |
| Tests | Swift Testing, named `featureName_condition_expectedResult` |
| Test seams | source → document, document → HTML / `AnyView` |
| Bug fixes | add a regression test that fails first |
| Public API | `///` docs; update the matching guide in `Docs/` |
| Design | read [Architecture](Docs/Architecture.md) before adding a seam |

## Reporting a bug

Include the smallest Markdown that reproduces it, expected and actual output, and OS, Swift and package versions.

## Release

SemVer. Tests pass, docs and `CHANGELOG.md` updated, tag, GitHub release.

Contributions are licensed under [MIT](LICENSE).
