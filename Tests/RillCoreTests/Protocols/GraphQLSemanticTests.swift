import Foundation
import XCTest

@testable import RillCore

final class GraphQLSemanticTests: XCTestCase {
    private func schema() throws -> GraphQLSchema {
        try GraphQLSchema(
            Data(
                #"""
                {"__schema":{"directives":[
                 {"name":"trace","locations":["QUERY","FIELD"],"isRepeatable":true,
                  "args":[{"name":"id","type":{"kind":"NON_NULL","ofType":{"name":"String"}}}]},
                 {"name":"audit","locations":["QUERY"],"args":[]}
                ],"types":[
                 {"kind":"OBJECT","name":"Query","fields":[
                  {"name":"node","type":{"name":"Node"},"args":[
                    {"name":"filter","type":{"name":"Choice"}},
                    {"name":"options","type":{"name":"Options"}},
                    {"name":"id","type":{"name":"Identifier"}},
                    {"name":"enabled","type":{"name":"Boolean"}}]},
                  {"name":"first","type":{"name":"String"}},
                  {"name":"second","type":{"name":"String"}}
                 ]},
                 {"kind":"OBJECT","name":"Subscription","fields":[
                  {"name":"alpha","type":{"name":"String"}},{"name":"beta","type":{"name":"String"}}]},
                 {"kind":"UNION","name":"Node","possibleTypes":[{"name":"A"},{"name":"B"}]},
                 {"kind":"OBJECT","name":"A","fields":[{"name":"title","type":{"name":"String"}}]},
                 {"kind":"OBJECT","name":"B","fields":[{"name":"text","type":{"name":"String"}},{"name":"count","type":{"name":"Int"}}]},
                 {"kind":"INPUT_OBJECT","name":"Choice","isOneOf":true,"inputFields":[
                  {"name":"a","type":{"name":"String"}},{"name":"b","type":{"name":"Int"}}]},
                 {"kind":"INPUT_OBJECT","name":"Options","inputFields":[
                  {"name":"a","type":{"name":"String"}},{"name":"b","type":{"name":"Int"}}]},
                 {"kind":"SCALAR","name":"Identifier","specifiedByURL":"https://www.rfc-editor.org/rfc/rfc9562"},
                 {"kind":"SCALAR","name":"Boolean"}
                ]}}
                """#.utf8))
    }

    private func issues(
        _ query: String, _ values: String = "{}", using schema: GraphQLSchema? = nil
    ) throws -> [GraphQLDiagnostic] {
        var config = GraphQLConfiguration()
        config.query = query
        config.variables = values
        return try GraphQL.check(config, schema: schema ?? self.schema())
    }

    func testDirectiveAndTypeAwareCompletions() throws {
        let schema = try schema()
        XCTAssertEqual(
            schema.completions(
                before: "{ node { ...", prefix: "",
                after: " } } fragment Fields on A { title } fragment Bad on Query { first }"),
            ["Fields", "on"])
        XCTAssertEqual(schema.completions(before: "{ # prior comment\n  ", prefix: "fi"), ["first"])
        XCTAssertEqual(schema.completions(before: "query X @", prefix: ""), ["audit", "trace"])
        XCTAssertEqual(schema.completions(before: "query X @audit @", prefix: ""), ["trace"])
        XCTAssertEqual(
            schema.completions(before: "{ first @", prefix: ""), ["include", "skip", "trace"])
        XCTAssertEqual(schema.completions(before: "{ first @trace(", prefix: ""), ["id"])
        XCTAssertEqual(
            schema.completions(before: "{ node(enabled:", prefix: ""), ["false", "true"])
        XCTAssertEqual(
            schema.completions(before: "{ node { ... on ", prefix: ""), ["A", "B", "Node"])
        XCTAssertEqual(
            schema.completions(before: "{ ", prefix: "__"), ["__schema", "__type", "__typename"])
        XCTAssertEqual(
            schema.completions(before: "subscription { ", prefix: ""), ["alpha", "beta"])
        XCTAssertEqual(
            try issues(#"query X @trace(id:"x") @trace(id:"y") { first @skip(if:true) }"#), [])
        for query in [
            "{ first @audit }", "{ first @trace }", "{ first @trace(id:1) }", "{ first @bad }",
            "query X @audit @audit { first }", "query X @skip(if:true) { first }",
        ] {
            XCTAssertFalse(try issues(query).isEmpty, query)
        }
    }

    func testMergesArgumentsFragmentsAndExclusiveShapes() throws {
        let accepted = [
            #"{ node(options:{a:"\u{41}"}) { __typename } node(options:{a:"A"}) { __typename } }"#,
            #"{ node(options:{a:"1",b:2},enabled:true) { __typename } node(enabled:true,options:{b:2,a:"1"}) { __typename } }"#,
            "{ node { ... on A { name:title } ... on B { name:text } } }",
            "{ first ...Fields } fragment Fields on Query { first }",
            "{ node { ... on A { title } } node { ... on A { title } } }",
        ]
        for query in accepted { XCTAssertEqual(try issues(query), [], query) }
        for query in [
            "{ first first:second }",
            "{ first ...Fields } fragment Fields on Query { first:second }",
            "{ node(enabled:false) { __typename } node(enabled:true) { __typename } }",
            "{ node { ... on A { name:title } ... on B { name:count } } }",
            "{ node { ... on A { name:title } } node { ... on A { name:__typename } } }",
        ] {
            XCTAssertTrue(try issues(query).contains { $0.message.contains("Conflicting") }, query)
        }
    }

    func testSubscriptionsAndOneOfInputs() throws {
        XCTAssertEqual(
            try issues("subscription { ...Root } fragment Root on Subscription { alpha }"), [])
        for query in [
            "subscription { alpha beta }", "subscription { __typename }",
            "subscription { alpha @include(if:true) }",
            "{ node(filter:{}) { __typename } }", "{ node(filter:{a:null}) { __typename } }",
            #"{ node(filter:{a:"S",b:1}) { __typename } }"#,
        ] {
            XCTAssertFalse(try issues(query).isEmpty, query)
        }
        XCTAssertFalse(
            try issues(#"query Q($a:String="x") { node(filter:{a:$a}) { __typename } }"#).isEmpty)
        let query = "query Q($v:Choice!) { node(filter:$v) { __typename } }"
        XCTAssertEqual(try issues(query, #"{"v":{"a":"S"}}"#), [])
        XCTAssertFalse(try issues(query, #"{"v":{"b":null}}"#).isEmpty)
        XCTAssertFalse(try issues(query, #"{"v":{"a":"S","b":4}}"#).isEmpty)
    }

    func testScalarSpecificationsAndExplicitLocalOverrides() throws {
        var schema = try schema()
        XCTAssertEqual(schema.customScalars, ["Identifier"])
        XCTAssertEqual(schema.scalarRule("Identifier"), .uuid)
        let query = "query Q($v:Identifier!) { node(id:$v) { __typename } }"
        XCTAssertEqual(try issues(query, #"{"v":"10000000-0000-0000-0000-000000000001"}"#), [])
        XCTAssertFalse(try issues(query, #"{"v":"no"}"#).isEmpty)
        XCTAssertFalse(try issues(#"{ node(id:"no") { __typename } }"#).isEmpty)
        schema.setScalarRule(.integer, for: "Identifier")
        XCTAssertEqual(try issues(query, #"{"v":10}"#, using: schema), [])
        XCTAssertEqual(try issues("{ node(id:10) { __typename } }", using: schema), [])
        XCTAssertFalse(try issues("{ node(id:10.5) { __typename } }", using: schema).isEmpty)
        schema.setScalarRule(.object, for: "Identifier")
        XCTAssertEqual(
            try issues("{ node(id:{whatever:[1,2]}) { __typename } }", using: schema), [])
        schema.setScalarRule(.dateTime, for: "Identifier")
        XCTAssertEqual(try issues(query, #"{"v":"2025-04-03T12:15:42.045Z"}"#, using: schema), [])
        XCTAssertFalse(try issues(query, #"{"v":"yesterday"}"#, using: schema).isEmpty)
    }
}
