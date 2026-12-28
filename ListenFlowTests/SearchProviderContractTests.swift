import XCTest
@testable import ListenFlow

final class SearchProviderContractTests: XCTestCase {
    func testSearchUsesCursorPagination() async throws {
        let provider = InMemorySearchProvider(
            searchResponses: [
                InMemorySearchProvider.SearchKey(query: "示例", cursor: nil): .page(SimulationFixtures.firstPage),
                InMemorySearchProvider.SearchKey(query: "示例", cursor: "fixture-page-2"): .page(SimulationFixtures.secondPage)
            ]
        )

        let firstPage = try await provider.search(
            SearchRequest(query: "  示例  ", pageSize: 20)
        )
        XCTAssertEqual(firstPage, SimulationFixtures.firstPage)

        let secondPage = try await provider.search(
            SearchRequest(query: "示例", cursor: " fixture-page-2 ", pageSize: 20)
        )
        XCTAssertEqual(secondPage, SimulationFixtures.secondPage)
        XCTAssertNil(secondPage.nextCursor)
    }

    func testChannelItemsReturnsConfiguredPage() async throws {
        let provider = InMemorySearchProvider(
            channelResponses: [
                InMemorySearchProvider.ChannelKey(
                    channelURL: SimulationFixtures.channelLink,
                    cursor: nil
                ): .page(SimulationFixtures.channelPage)
            ]
        )

        let page = try await provider.channelItems(
            ChannelItemsRequest(channelURL: SimulationFixtures.channelLink)
        )

        XCTAssertEqual(page, SimulationFixtures.channelPage)
    }

    func testSearchMapsNoResultsAndFailureClassifications() async {
        await assertSearchError(.noResults, query: "空结果")
        await assertSearchError(.unsupportedSource)
        await assertSearchError(.authorizationRequired)
        await assertSearchError(.networkUnavailable)
        await assertSearchError(.requestFailed)
        await assertSearchError(.cancelled)
    }

    func testSearchRejectsInvalidRequests() async {
        let provider = InMemorySearchProvider(defaultResponse: .page(SimulationFixtures.firstPage))
        let longQuery = String(repeating: "a", count: 101)
        let invalidRequests = [
            SearchRequest(query: "   "),
            SearchRequest(query: longQuery),
            SearchRequest(query: "示例", pageSize: 0),
            SearchRequest(query: "示例", pageSize: 51),
            SearchRequest(query: "示例", cursor: "   ")
        ]

        for request in invalidRequests {
            do {
                _ = try await provider.search(request)
                XCTFail("Expected invalidRequest for \(request)")
            } catch let error as SearchProviderError {
                XCTAssertEqual(error, .invalidRequest)
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
        }

        do {
            _ = try await provider.channelItems(
                ChannelItemsRequest(
                    channelURL: URL(string: "http://example.invalid/channel/fixture")!
                )
            )
            XCTFail("Expected invalidRequest for non-HTTPS channel URL")
        } catch let error as SearchProviderError {
            XCTAssertEqual(error, .invalidRequest)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testDefaultResponseIsReturnedWhenUnconfigured() async {
        let provider = InMemorySearchProvider(defaultResponse: .failure(.noResults))

        do {
            _ = try await provider.search(SearchRequest(query: "未配置"))
            XCTFail("Expected default noResults response")
        } catch let error as SearchProviderError {
            XCTAssertEqual(error, .noResults)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    private func assertSearchError(
        _ expected: SearchProviderError,
        query: String = "示例",
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let provider = InMemorySearchProvider(defaultResponse: .failure(expected))

        do {
            _ = try await provider.search(SearchRequest(query: query))
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch let error as SearchProviderError {
            XCTAssertEqual(error, expected, file: file, line: line)
        } catch {
            XCTFail("Unexpected error: \(error)", file: file, line: line)
        }
    }
}
