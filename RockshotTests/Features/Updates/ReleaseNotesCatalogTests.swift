//
//  ReleaseNotesCatalogTests.swift
//  RockshotTests
//

@testable import Rockshot
import XCTest

final class ReleaseNotesCatalogTests: XCTestCase {
  func testUpgradeVersionToAnnounce_skipsWhenOnboardingIncomplete() {
    XCTAssertNil(
      ReleaseNotesCatalog.upgradeVersionToAnnounce(
        currentVersion: "2.4.3",
        lastSeenVersion: nil,
        onboardingCompleted: false
      )
    )
    XCTAssertNil(
      ReleaseNotesCatalog.upgradeVersionToAnnounce(
        currentVersion: "2.4.3",
        lastSeenVersion: "2.4.2",
        onboardingCompleted: false
      )
    )
  }

  func testUpgradeVersionToAnnounce_triggersOnceWhenVersionChangesAfterOnboarding() {
    XCTAssertEqual(
      ReleaseNotesCatalog.upgradeVersionToAnnounce(
        currentVersion: "2.4.3",
        lastSeenVersion: "2.4.2",
        onboardingCompleted: true
      ),
      "2.4.3"
    )
    XCTAssertEqual(
      ReleaseNotesCatalog.upgradeVersionToAnnounce(
        currentVersion: "2.4.3",
        lastSeenVersion: nil,
        onboardingCompleted: true
      ),
      "2.4.3"
    )
    XCTAssertNil(
      ReleaseNotesCatalog.upgradeVersionToAnnounce(
        currentVersion: "2.4.3",
        lastSeenVersion: "2.4.3",
        onboardingCompleted: true
      )
    )
  }

  func testParseAppcastXML_extractsVersionBuildHeadlineAndHighlights() {
    let sampleXML = """
    <?xml version="1.0" encoding="utf-8"?>
    <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
      <channel>
        <title>Rockshot</title>
        <item>
          <title>Version 2.4.3</title>
          <pubDate>Sat, 06 Dec 2026 07:00:00 +0000</pubDate>
          <sparkle:version>254</sparkle:version>
          <sparkle:shortVersionString>2.4.3</sparkle:shortVersionString>
          <description><![CDATA[
            <h3>丝滑增量更新与无头教程 CLI</h3>
            <ul>
              <li>支持 Sparkle .delta 二进制差分更新</li>
              <li>新增 rockshot annotate 无头美化与步骤打标</li>
            </ul>
          ]]></description>
        </item>
      </channel>
    </rss>
    """
    let parsed = ReleaseNotesCatalog.parseAppcastXML(Data(sampleXML.utf8))
    XCTAssertEqual(parsed.count, 1)
    XCTAssertEqual(parsed[0].version, "2.4.3")
    XCTAssertEqual(parsed[0].build, "254")
    XCTAssertEqual(parsed[0].headline, "丝滑增量更新与无头教程 CLI")
    XCTAssertEqual(parsed[0].highlights.count, 2)
    XCTAssertTrue(parsed[0].highlights[0].contains(".delta"))
  }

  func testBundledCatalog_containsCurrentVersionAndUpstreamLinks() {
    XCTAssertEqual(ReleaseNotesCatalog.bundledEntries.first?.version, ReleaseNotesCatalog.currentShortVersion)
    XCTAssertTrue(ReleaseNotesCatalog.snapzyLineageReadmeURL.hasPrefix("https://github.com/joeseesun/rockshot#"))
    XCTAssertEqual(ReleaseNotesCatalog.snapzyRepositoryURL, "https://github.com/duongductrong/Snapzy")
  }
}
