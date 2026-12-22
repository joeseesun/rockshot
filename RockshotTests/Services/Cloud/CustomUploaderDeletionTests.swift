//
//  CustomUploaderDeletionTests.swift
//  RockshotTests
//

import Foundation
import XCTest
@testable import Rockshot

private final class StubDeletionURLProtocol: URLProtocol {
  static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let handler = Self.handler else {
      client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
      return
    }
    do {
      let (response, data) = try handler(request)
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: data)
      client?.urlProtocolDidFinishLoading(self)
    } catch {
      client?.urlProtocol(self, didFailWithError: error)
    }
  }

  override func stopLoading() {}
}

private final class DeletionStubSecrets: CustomUploaderSecretResolving {
  var values: [String: String]
  init(values: [String: String]) { self.values = values }
  func secretValue(named name: String) -> String? { values[name] }
  func storeSecret(name: String, value: String) throws { values[name] = value }
}

final class CustomUploaderDeletionTests: XCTestCase {
  override func tearDown() {
    StubDeletionURLProtocol.handler = nil
    super.tearDown()
  }

  private func makeEngine() -> CustomUploaderEngine {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubDeletionURLProtocol.self]
    return CustomUploaderEngine(sessionConfiguration: config)
  }

  func testDeleteSupportsAllMethodsAndResolvesSecretHeadersWithoutContentType() async throws {
    let targetURL = URL(string: "https://example.com/delete/abc123")!
    let engine = makeEngine()

    for method in CustomUploader.DeletionHTTPMethod.allCases {
      let uploader = CustomUploader(
        name: "Test",
        url: "https://example.com/upload",
        headers: [
          .init("Authorization", "Bearer {secret:TOKEN}"),
          .init("Content-Type", "multipart/form-data"),
          .init("Content-Length", "1234"),
        ],
        deletionURL: .jsonPath("delete_url"),
        deletionMethod: method
      )

      var captured: URLRequest?
      StubDeletionURLProtocol.handler = { req in
        captured = req
        let response = HTTPURLResponse(url: targetURL, statusCode: 204, httpVersion: nil, headerFields: nil)!
        return (response, Data())
      }

      try await engine.delete(at: targetURL, using: uploader, secrets: DeletionStubSecrets(values: ["TOKEN": "s3cr3t"]))
      XCTAssertEqual(captured?.httpMethod, method.rawValue)
      XCTAssertEqual(captured?.value(forHTTPHeaderField: "Authorization"), "Bearer s3cr3t")
      XCTAssertNil(captured?.value(forHTTPHeaderField: "Content-Type"))
      XCTAssertNil(captured?.value(forHTTPHeaderField: "Content-Length"))
    }
  }

  func testDeleteThrowsOnNon2xxResponse() async {
    let targetURL = URL(string: "https://example.com/delete/missing")!
    let engine = makeEngine()
    let uploader = CustomUploader(name: "Test", url: "https://example.com/upload", deletionMethod: .delete)

    StubDeletionURLProtocol.handler = { _ in
      let response = HTTPURLResponse(url: targetURL, statusCode: 404, httpVersion: nil, headerFields: nil)!
      return (response, Data("Not Found".utf8))
    }

    do {
      try await engine.delete(at: targetURL, using: uploader, secrets: nil)
      XCTFail("Expected 404 to throw")
    } catch let error as CloudError {
      if case .uploadFailed(let status, _) = error {
        XCTAssertEqual(status, 404)
      } else {
        XCTFail("Unexpected CloudError: \(error)")
      }
    } catch {
      XCTFail("Unexpected error: \(error)")
    }
  }

  func testLegacyUploaderJSONDefaultsDeletionMethodToDelete() throws {
    let legacyJSON = """
    {
      "name": "Legacy",
      "method": "POST",
      "url": "https://example.com/upload",
      "headers": [],
      "query": [],
      "body": { "type": "binary" },
      "responseURL": { "type": "plainText" },
      "timeout": 30
    }
    """
    let decoded = try JSONDecoder().decode(CustomUploader.self, from: Data(legacyJSON.utf8))
    XCTAssertEqual(decoded.deletionMethod, .delete)
  }
}
