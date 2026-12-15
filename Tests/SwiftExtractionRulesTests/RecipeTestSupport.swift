import Foundation
@testable import SwiftExtractionRules

/// A page recipe from parts; every list defaults to empty.
func pageRecipe(
    blocks: [String] = [],
    scripts: [String] = [],
    reads: [DOMRead] = [],
    ready: ReadyCondition? = nil,
    anyOf: [ReadyCondition]? = nil
) -> PageRecipe {
    PageRecipe(jsonBlocks: blocks, scriptTexts: scripts, reads: reads, ready: anyOf ?? ready.map { [$0] })
}

/// A readiness condition from parts.
func readyCondition(_ selector: String = "p", contains: String? = nil) -> ReadyCondition {
    ReadyCondition(selector: selector, contains: contains)
}

/// A path readiness condition from its prefix.
func pathCondition(_ prefix: String) -> ReadyCondition {
    ReadyCondition(pathPrefix: prefix)
}

/// A DOM read with a plain text read and no exclusions unless given.
func domRead(
    _ name: String = "caption",
    _ selector: String = "p",
    _ read: DOMRead.Kind = .text,
    excluding: [String] = []
) -> DOMRead {
    DOMRead(name: name, selector: selector, read: read, excluding: excluding)
}

/// A fetch recipe from parts.
func fetchRecipe(
    path: String = "/items/{code}/",
    query: [(String, String)] = [],
    headers: [(String, String)] = []
) -> FetchRecipe {
    FetchRecipe(
        path: path,
        query: query.map { FetchRecipe.Field(name: $0.0, value: $0.1) },
        headers: headers.map { FetchRecipe.Field(name: $0.0, value: $0.1) }
    )
}

/// The rejection a throwing body raises, or `nil` if it does not throw.
func rejected(_ body: () throws(ExtractionRejection) -> Void) -> ExtractionRejection? {
    do throws(ExtractionRejection) {
        try body()
        return nil
    } catch {
        return error
    }
}

/// The rejection from validating a page recipe, or `nil`.
func pageRejection(_ recipe: PageRecipe) -> ExtractionRejection? {
    rejected { () throws(ExtractionRejection) in try RecipeValidator.validate(recipe) }
}

/// The rejection from validating a fetch recipe, or `nil`.
func fetchRejection(
    _ recipe: FetchRecipe,
    parameters: Set<String> = ["code"],
    allowed: Set<String> = ["Accept", "Accept-Language", "X-Requested-With"]
) -> ExtractionRejection? {
    rejected { () throws(ExtractionRejection) in
        try RecipeValidator.validate(recipe, parameters: parameters, allowedHeaders: allowed)
    }
}
