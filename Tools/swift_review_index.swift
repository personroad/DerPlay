import Foundation
import SwiftSyntax
import SwiftParser
import SwiftParserDiagnostics

struct Entry: Codable {
    let line: Int
    let declaration: String
    let scopes: [String]
}
final class Index: SyntaxVisitor {
    let converter: SourceLocationConverter
    var entries: [Entry] = []
    init(_ tree: SourceFileSyntax) {
        converter = SourceLocationConverter(fileName: "review.swift", tree: tree)
        super.init(viewMode: .sourceAccurate)
    }
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        guard node.body != nil else { return .skipChildren }
        var scopes: [String] = []
        var parent = node.parent
        while let p = parent {
            if p.is(SourceFileSyntax.self) { break }
            if p.is(MemberBlockItemSyntax.self) || p.is(MemberBlockItemListSyntax.self) || p.is(MemberBlockSyntax.self) || p.is(CodeBlockItemSyntax.self) || p.is(CodeBlockItemListSyntax.self) {
                parent = p.parent
                continue
            }
            // Preserve complete type headers (attributes, inheritance, constraints).
            let block: MemberBlockSyntax
            if let n = p.as(ClassDeclSyntax.self) { block = n.memberBlock }
            else if let n = p.as(StructDeclSyntax.self) { block = n.memberBlock }
            else if let n = p.as(EnumDeclSyntax.self) { block = n.memberBlock }
            else if let n = p.as(ActorDeclSyntax.self) { block = n.memberBlock }
            else if let n = p.as(ExtensionDeclSyntax.self) { block = n.memberBlock }
            else { return .skipChildren } // local or conditional scope: fail closed
            let length = block.leftBrace.endPositionBeforeTrailingTrivia.utf8Offset - p.position.utf8Offset
            scopes.insert(String(decoding: p.description.utf8.prefix(length), as: UTF8.self), at: 0)
            parent = p.parent
        }
        entries.append(Entry(line: converter.location(for: node.positionAfterSkippingLeadingTrivia).line, declaration: node.description, scopes: scopes))
        return .skipChildren
    }
}
let data = FileHandle.standardInput.readDataToEndOfFile()
guard let source = String(data: data, encoding: .utf8) else { exit(2) }
let tree = Parser.parse(source: source)
guard ParseDiagnosticsGenerator.diagnostics(for: tree).isEmpty else { exit(2) }
let index = Index(tree)
index.walk(tree)
FileHandle.standardOutput.write(try JSONEncoder().encode(index.entries))
