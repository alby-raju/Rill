import Foundation
import XCTest

@testable import RillCore

final class GraphQLEditingTests: XCTestCase {
    private func schema() throws -> GraphQLSchema {
        try GraphQLSchema(
            Data(
                #"""
                {"data":{"__schema":{"queryType":{"name":"Root"},"mutationType":{"name":"Writes"},"types":[
                  {"kind":"OBJECT","name":"Root","fields":[
                    {"name":"items","type":{"kind":"NON_NULL","ofType":{"kind":"LIST","ofType":{"kind":"OBJECT","name":"Item"}}},
                     "args":[{"name":"filter","type":{"kind":"INPUT_OBJECT","name":"Filter"}}]}]},
                  {"kind":"OBJECT","name":"Writes","fields":[
                    {"name":"save","type":{"kind":"OBJECT","name":"Item"},
                     "args":[{"name":"id","type":{"kind":"NON_NULL","ofType":{"kind":"SCALAR","name":"ID"}}}]}]},
                  {"kind":"OBJECT","name":"Item","fields":[
                    {"name":"title","type":{"kind":"SCALAR","name":"String"}},
                    {"name":"related","type":{"kind":"OBJECT","name":"Item"}}]},
                  {"kind":"INPUT_OBJECT","name":"Filter","inputFields":[
                    {"name":"color","type":{"kind":"NON_NULL","ofType":{"kind":"ENUM","name":"Color"}}},
                    {"name":"active","type":{"kind":"SCALAR","name":"Boolean"}}]},
                  {"kind":"ENUM","name":"Color","enumValues":[{"name":"BLUE"},{"name":"RED"}]}
                ]}}}
                """#.utf8))
    }

    func testCaretCompletionTracksOperationAliasReturnTypeInputAndEnum() throws {
        let schema = try schema()
        XCTAssertEqual(schema.completions(before: "mutation Update { ", prefix: "s"), ["save"])
        XCTAssertEqual(
            schema.completions(before: "{ alias: items { related { ", prefix: "t"), ["title"])
        XCTAssertEqual(schema.completions(before: "{ items(", prefix: ""), ["filter"])
        XCTAssertEqual(
            schema.completions(before: "{ items(filter: { ", prefix: ""), ["active", "color"])
        XCTAssertEqual(
            schema.completions(before: "{ items(filter: { color: ", prefix: ""), ["BLUE", "RED"])
        XCTAssertEqual(
            schema.completions(before: "mutation M($id: ID!, $s: String) { save(id: $", prefix: ""),
            ["id"])
        XCTAssertTrue(schema.completions(before: "{ items { ", prefix: "save").isEmpty)
        XCTAssertTrue(schema.completions(before: "{ # comment ", prefix: "i").isEmpty)
    }

    func testSchemaChecksVariablesArgumentsFragmentsSelectionsAndInputValues() throws {
        let schema = try schema()
        var config = GraphQLConfiguration()
        config.query =
            "query Q($filter: Filter!) { items(filter: $filter) { ...Fields } } fragment Fields on Item { title }"
        config.variables = #"{"filter":{"color":"RED","active":true}}"#
        XCTAssertEqual(try GraphQL.check(config, schema: schema), [])
        config.variables = #"{"filter":{"color":"ORANGE","active":9}}"#
        XCTAssertEqual(try GraphQL.check(config, schema: schema).count, 2)
        for query in [
            "mutation { save { title } }", "{ items { missing } }", "{ items }",
            "{ items(unknown: 2) { title } }", "{ items { title { missing } } }",
            "{ items(filter: {color: BAD}) { title } }", "{ items(filter: {}) { title } }",
            "mutation Bad($id: Int!) { save(id: $id) { title } }", "{ items { ...unknown } }",
            "{ items { ...C } } fragment C on Item { ...C }",
            "{ items { ... on Root { __typename } } }",
            "mutation { save(id: $id) { title } }", "query Test { items { title }", "{ }",
        ] {
            config.query = query
            XCTAssertFalse(try GraphQL.check(config, schema: schema).isEmpty, query)
        }
    }
    func testFormattingPreservesCommentsAndLiteralsAndHandlesLimits() throws {
        let query = #"""
            query Pick($a:Int=1 $b:Boolean=false){# comment
            alias:items(filter:{n:$a active:$b text:"a } # b" title:"""unchanged { # }"""}){title related{title}}}
            """#
        let formatted = try GraphQL.formatted(query)
        XCTAssertTrue(formatted.contains("query Pick($a: Int = 1, $b: Boolean = false) {"))
        XCTAssertTrue(formatted.contains("  # comment\n  alias: items("))
        XCTAssertTrue(formatted.contains("    related {\n      title\n    }"))
        XCTAssertTrue(formatted.contains(#"text: "a } # b""#))
        XCTAssertTrue(formatted.contains(#"title: """unchanged { # }""""#))
        XCTAssertEqual(try GraphQL.formatted(formatted), formatted)
        XCTAssertThrowsError(try GraphQL.formatted("{ field("))
        XCTAssertThrowsError(try GraphQL.formatted(String(repeating: "{ field ", count: 70)))
    }

    func testExportKeepsOnlyNamedOperationAndTransitiveFragments() throws {
        var config = GraphQLConfiguration()
        config.query = """
            query First { a } query Second { b { ...B } }
            fragment B on B { ...Leaf } fragment Leaf on B { title }
            fragment Unused on B { c }
            """
        XCTAssertThrowsError(try GraphQL.singleOperation(config))
        config.operationName = "Second"
        let document = try GraphQL.singleOperation(config)
        XCTAssertTrue(document.contains("query Second"))
        XCTAssertTrue(document.contains("fragment B"))
        XCTAssertTrue(document.contains("fragment Leaf"))
        XCTAssertFalse(document.contains("First"))
        XCTAssertFalse(document.contains("Unused"))
        config.operationName = "Unknown"
        XCTAssertThrowsError(try GraphQL.singleOperation(config))
    }
}
