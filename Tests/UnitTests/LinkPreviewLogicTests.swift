import XCTest
@testable import ALADDIN

final class LinkPreviewLogicTests: XCTestCase {
    func testMakeJoinsThePublicPath() {
        let service = LinkPreviewService.make(
            baseURL: "https://aladdin-ai.ru",
            transport: RecordingTransport()
        )
        XCTAssertEqual(service.endpoint.absoluteString, "https://aladdin-ai.ru/api/public/link-preview")
    }

    func testPublicPathStaysBesideThePaidCheck() {
        XCTAssertEqual(AppConfig.Endpoint.publicLinkPreview, LinkPreviewService.path)
        XCTAssertFalse(AppConfig.apiBaseURL.hasSuffix("/"))
        XCTAssertFalse(AppConfig.apiBaseURL.hasSuffix("/api"))
    }

    func testHttpURLIsKept() {
        XCTAssertEqual(
            LinkQRPayload.httpURL(from: "  https://example.com/path  "),
            "https://example.com/path"
        )
    }

    func testFamilyCodeAndPlainTextAreNotLinks() {
        XCTAssertNil(LinkQRPayload.httpURL(from: "ALADDIN-FAMILY-123456"))
        XCTAssertNil(LinkQRPayload.httpURL(from: "просто текст"))
        XCTAssertNil(LinkQRPayload.httpURL(from: "file:///etc/passwd"))
    }

    func testSnapshotDecodesFinalAddress() throws {
        let json = """
        {"original":"https://a.test","final_url":"https://b.test/x","host":"b.test","homograph":true,"redirects":1}
        """.data(using: .utf8)!
        let snapshot = try XCTUnwrap(LinkPreviewDecoding.snapshot(from: json))
        XCTAssertEqual(snapshot.finalURL, "https://b.test/x")
        XCTAssertTrue(snapshot.homograph)
        XCTAssertEqual(snapshot.redirects, 1)
    }

    func testPrivateTargetIsRefusedAndTimeoutIsNotSuccess() {
        XCTAssertEqual(
            LinkPreviewDecoding.failure(status: 400, body: Data(#"{"detail":"private_target"}"#.utf8)),
            .refused
        )
        XCTAssertEqual(
            LinkPreviewDecoding.failure(status: 502, body: Data(#"{"detail":"upstream_timeout"}"#.utf8)),
            .network
        )
        XCTAssertEqual(
            LinkPreviewDecoding.failure(status: 429, body: Data(#"{"detail":{"error":"rate_limit"}}"#.utf8)),
            .rate
        )
    }

    func testServiceDoesNotCallNetworkForEmptyOrNonLink() async {
        let transport = RecordingTransport()
        let service = LinkPreviewService(endpoint: URL(string: "https://example.invalid/api/public/link-preview")!, transport: transport)
        let empty = await service.preview("   ")
        let junk = await service.preview("не ссылка")
        XCTAssertEqual(empty, .failure(.empty))
        XCTAssertEqual(junk, .failure(.refused))
        XCTAssertEqual(transport.calls, 0)
    }

    func testServiceReturnsSnapshotWithoutOpeningAnything() async {
        let transport = RecordingTransport()
        transport.response = (
            200,
            Data(#"{"original":"https://example.com","final_url":"https://example.com","host":"example.com","homograph":false,"redirects":0}"#.utf8)
        )
        let service = LinkPreviewService(endpoint: URL(string: "https://example.invalid/api/public/link-preview")!, transport: transport)
        let result = await service.preview("https://example.com")
        guard case .success(let snapshot) = result else {
            return XCTFail("expected snapshot")
        }
        XCTAssertEqual(snapshot.host, "example.com")
        XCTAssertEqual(transport.calls, 1)
        XCTAssertFalse(transport.lastBody.contains("password"))
    }
}

private final class RecordingTransport: LinkPreviewTransport {
    var calls = 0
    var lastBody = ""
    var response: (Int, Data) = (500, Data())

    func post(url: URL, body: Data) async throws -> (Int, Data) {
        calls += 1
        lastBody = String(data: body, encoding: .utf8) ?? ""
        return response
    }
}
