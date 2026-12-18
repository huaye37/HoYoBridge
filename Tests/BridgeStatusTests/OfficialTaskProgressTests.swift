import Foundation
import Testing
@testable import BridgeStatus

struct OfficialTaskProgressTests {
  @Test func percentageDoesNotRoundUpToComplete() {
    #expect(OfficialTaskProgress(title: "校验", fraction: 0.99999).percentText == "99.9%")
    #expect(OfficialTaskProgress(title: "校验", fraction: 1).percentText == "100%")
    #expect(OfficialTaskProgress(title: "校验").percentText == nil)
  }
  @Test func updateUsesEnginePercentageAndDecimalBytesPerSecond() throws {
    let json = """
      {"status":"progressing","percent":0.75,"processedBytes":"80000000",
       "totalBytes":10000000000,"downloadSpeed":"650000"}
      """
    let event = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    let progress = OfficialTaskProgress(event: event, operation: .update)
    #expect(progress.title == "正在下载更新")
    #expect(progress.fraction == 0.0075)
    #expect(progress.detail == "80.00 MB / 10.00 GB · 650.00 KB/s")
  }

  @Test func byteFallbackRequiresConsistentCounters() {
    let event: [String: Any] = ["status": "progressing", "processedBytes": 1, "totalBytes": "4"]
    let progress = OfficialTaskProgress(event: event, operation: .install)
    #expect(progress.fraction == 0.25)
    #expect(progress.detail == "1 B / 4 B")
    for total: Any in [0, -1, "0", true, NSNull(), "18446744073709551616"] {
      var invalid = event
      invalid["totalBytes"] = total
      #expect(OfficialTaskProgress(event: invalid, operation: .install).fraction == nil)
    }
    let inconsistent = OfficialTaskProgress(event: [
      "status": "progressing", "processedBytes": 11, "totalBytes": 10
    ], operation: .repair)
    #expect(inconsistent.fraction == nil)
    #expect(inconsistent.detail == nil)
  }

  @Test func invalidValuesDoNotInventPercentOrSpeed() throws {
    for value: Any in [false, NSNumber(value: true), NSNull(), -1, 100.1, Double.infinity, Double.nan,
      "", "nan", "0x10", "10%", "1.2.3", "1e999"] {
      let progress = OfficialTaskProgress(event: [
        "status": "progressing", "percent": value, "downloadSpeed": value
      ], operation: .update)
      #expect(progress.fraction == nil)
      #expect(progress.detail == nil)
    }
    let json = #"{"status":"progressing","percent":true,"processedBytes":false,"totalBytes":1,"downloadSpeed":false}"#
    let event = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    let progress = OfficialTaskProgress(event: event, operation: .update)
    #expect(progress.fraction == nil)
    #expect(progress.detail == nil)
    for value in [0, 1, 100] {
      let numeric = OfficialTaskProgress(event: [
        "status": "progressing", "percent": NSNumber(value: value)
      ], operation: .update)
      #expect(numeric.fraction == Double(value) / 100)
    }
  }

  @Test func extractionAndVerificationHaveSeparateCounters() {
    var event: [String: Any] = [
      "status": "unzipping", "percent": "2.5", "processedBytes": 100,
      "totalBytes": 100, "downloadSpeed": 300_000
    ]
    let extraction = OfficialTaskProgress(event: event, operation: .update)
    #expect(extraction.title == "正在解压文件")
    #expect(extraction.fraction == 0.025)
    #expect(extraction.detail == nil)
    event["status"] = "verifying"
    event["percent"] = 0
    let verification = OfficialTaskProgress(event: event, operation: .update)
    #expect(verification.title == "正在校验文件")
    #expect(verification.fraction == 0)
    #expect(verification.detail == nil)
    event.removeValue(forKey: "percent")
    #expect(OfficialTaskProgress(event: event, operation: .update).fraction == nil)
  }

  @Test func pauseSuppressesSpeedAndReviewNeverReportsCompletion() {
    var event: [String: Any] = ["status": "progressing", "percent": 45, "downloadSpeed": 1_500_000]
    let transfer = OfficialTaskProgress(event: event, operation: .repair)
    #expect(transfer.detail == "1.50 MB/s")
    event["status"] = "cancelled"
    let paused = OfficialTaskProgress(event: event, operation: .repair)
    #expect(transfer.paused() == paused)
    #expect(paused.fraction == 0.45)
    #expect(paused.detail == nil)
    event["status"] = "success"
    event["percent"] = 99.0448
    let reviewing = OfficialTaskProgress(event: event, operation: .repair)
    #expect(reviewing == .reviewing(operation: .repair))
    #expect(reviewing.fraction == nil)
    #expect(reviewing.title.contains("复核"))
    for status in ["failed", "unknown", ""] {
      event["status"] = status
      let pending = OfficialTaskProgress(event: event, operation: .repair)
      #expect(pending.fraction == nil)
      #expect(pending.detail == nil)
    }
  }
}
