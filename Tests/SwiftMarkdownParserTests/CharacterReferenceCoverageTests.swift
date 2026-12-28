import Foundation
import Testing
@testable import SwiftMarkdownParser

@Suite struct CharacterReferenceCoverageTests {

    @Test(arguments: ["&", "&a", "[&"])
    func repeatedAmpersand_doubled_atMostDoublesTheWork(unit: String) throws {
        func accepts(_ count: Int, work: Int) -> Bool {
            let parser = SwiftMarkdownParser(resourceLimits: .init(maximumWork: work))
            return (try? parser.parse(String(repeating: unit, count: count))) != nil
        }
        let cost = try #require((1...20_000).first { accepts(200, work: $0) })
        #expect(accepts(400, work: 2 * cost + 50))
    }

    @Test @MainActor func reference_inNativeProjection_isDecoded() throws {
        let document = try SwiftMarkdownParser().parse("a &copy; *&amp;*")
        let plan = try NativeDocumentProjection(options: .init()).project(document)
        guard case let .paragraph(content)? = plan.blocks.first else {
            Issue.record("Expected a paragraph")
            return
        }
        #expect(content.accessibilityText == "a © &")
    }

    @Test(arguments: ["java&Tab;script:alert", "java&NewLine;script:alert", "&#47;&#47;evil.com", "/&Tab;/evil.com"])
    func decodedDestination_hidingItsSchemeOrHost_isNotLinked(destination: String) async throws {
        let document = try SwiftMarkdownParser().parse("[x](\(destination))")
        #expect(try await HTMLRenderer().renderFragment(document) == "<p>x</p>\n")
    }

    @Test func bareAutolink_withReference_escapesTheAmpersandOnce() async throws {
        let document = try SwiftMarkdownParser().parse("https://example.com/?a=1&amp;b=2")
        #expect(try await HTMLRenderer().renderFragment(document) == """
            <p><a href="https://example.com/?a=1&amp;b=2">https://example.com/?a=1&amp;b=2</a></p>

            """)
    }
}
