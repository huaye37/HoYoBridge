import Foundation
import Testing
@testable import BridgeStatus

struct OfficialTaskProgressTests {
  @Test func stagedPatchUsesMergeCounterEvenWhenTheEngineResetsItsDownloadCounter() {
    var meter = OfficialProgressTracker()
    let sample = meter.update(["status":"progressing", "type":"update", "processedBytes":"0",
      "totalBytes":"100", "writeBytes":"60", "totalWriteBytes":"100", "downloadSpeed":"0", "writeSpeed":"50"],
      operation:.update, patchStaged:true)
    #expect(sample.title == "正在合并更新" && sample.percentText == "60.00%")
    #expect(sample.detail == "补丁已下载   合并 60 B / 100 B" && sample.rates == "写入 50 B/s")
  }

  @Test func cacheAndRepairPreparationUseTheirOwnStages() {
    var meter = OfficialProgressTracker()
    let start = ContinuousClock.now
    let preparing = meter.update(["status":"pre_processing"], operation:.repair, at:start)
    #expect(preparing.title == "正在准备修复" && preparing.detail == "正在获取官方文件清单")
    #expect(preparing.liveDetail(at: start + .seconds(11)) == nil && meter.lastAdvance == start)
    let preview = meter.update(["status":"progressing", "type":"pre_download", "processedBytes":"77306978",
      "totalBytes":"4533391635", "percent":1.705279, "writeBytes":"0", "writeSpeed":"0"],
      operation:.install, at:start + .seconds(12))
    #expect(preview.title == "正在预下载" && preview.percentText == "1.71%")
    #expect(preview.rates == nil && preview.detail == "77.31 MB / 4.53 GB")
  }

  @Test func percentageDoesNotRoundUpToComplete() {
    #expect(OfficialTaskProgress(title: "校验", fraction: 0.99999).percentText == "99.99%")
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
    #expect(progress.detail == "80.00 MB / 10.00 GB")
    #expect(progress.rates == "下载 650.00 KB/s")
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
      #expect(progress.rates == nil)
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
    #expect(verification.title == "官方正在校验文件")
    #expect(verification.fraction == 0)
    #expect(verification.detail == nil)
    event.removeValue(forKey: "percent")
    #expect(OfficialTaskProgress(event: event, operation: .update).fraction == nil)
  }

  @Test func pauseSuppressesSpeedAndReviewNeverReportsCompletion() {
    var event: [String: Any] = ["status": "progressing", "percent": 45, "downloadSpeed": 1_500_000]
    let transfer = OfficialTaskProgress(event: event, operation: .repair)
    #expect(transfer.rates == "下载 1.50 MB/s")
    event["status"] = "cancelled"
    let paused = OfficialTaskProgress(event: event, operation: .repair)
    #expect(transfer.paused() == paused)
    #expect(paused.fraction == 0.45)
    #expect(paused.detail == nil)
    #expect(paused.rates == nil && paused.lastAdvance == nil)
    event["status"] = "success"
    event["percent"] = 99.0448
    let confirming = OfficialTaskProgress(event: event, operation: .repair)
    #expect(confirming == .confirming(operation: .repair))
    #expect(confirming.fraction == nil)
    #expect(confirming.title == "正在确认修复结果")
    for status in ["failed", "unknown", ""] {
      event["status"] = status
      let pending = OfficialTaskProgress(event: event, operation: .repair)
      #expect(pending.fraction == nil)
      #expect(pending.detail == nil)
    }
  }

  @Test func downloadBurstsAndPatchWritesHaveIndependentSpeeds() {
    let start = ContinuousClock.now
    var meter = OfficialProgressTracker()
    var event: [String: Any] = ["status":"progressing", "percent":84.95, "processedBytes":"9385313050",
      "totalBytes":"10993018635", "downloadSpeed":"5878370", "writeBytes":"9300000000", "writeSpeed":"9000000"]
    _ = meter.update(event, operation: .update, at: start)
    event["writeBytes"] = "9306000000"
    let writing = meter.update(event, operation: .update, at: start + .seconds(2))
    #expect(writing.title == "正在下载并写入更新" && writing.percentText == "84.95%")
    #expect(writing.detail == "9.39 GB / 10.99 GB")
    #expect(writing.rates == "下载 0 B/s   写入 3.00 MB/s")
    event["processedBytes"] = "9438113050"
    let burst = meter.update(event, operation: .update, at: start + .seconds(3))
    #expect(burst.rates == "下载 17.60 MB/s   写入 2.00 MB/s")
    event["downloadSpeed"] = "1900000"
    let quiet = meter.update(event, operation: .update, at: start + .seconds(6))
    #expect(quiet.title == writing.title && burst.title == writing.title)
    #expect(quiet.rates == "下载 0 B/s   写入 0 B/s")
    #expect(quiet.liveDetail(at: start + .seconds(9)) == "6 秒未收到新进度")
    event["writeBytes"] = "9306000127"
    let small = meter.update(event, operation: .update, at: start + .seconds(9))
    #expect(small.lastAdvance == start + .seconds(9) && small.rates?.contains("写入 42 B/s") == true)
    #expect(small.elapsed(at: start + .seconds(10)) == "00:10")
    #expect(small.elapsed(at: start + .seconds(3661)) == "1:01:01")
  }

  @Test func verificationUsesItsOwnCounterEvenWhenDownloadIsFull() {
    let start = ContinuousClock.now
    var meter = OfficialProgressTracker()
    var event: [String: Any] = ["status":"progressing", "percent":99.8888, "processedBytes":"10993018635",
      "totalBytes":"10993018635", "writeBytes":"10980800875", "totalWriteBytes":"10993018635",
      "downloadSpeed":"0", "writeSpeed":"5566092"]
    let patch = meter.update(event, operation: .update, at: start)
    #expect(patch.percentText == "99.89%")
    #expect(patch.title == "正在合并更新" && patch.detail == "补丁已下载   合并 10.98 GB / 10.99 GB")
    #expect(patch.rates == "写入 5.57 MB/s")
    event = ["status":"verifying", "processedBytes":"20695208770", "totalBytes":"20695208770",
      "totalWriteBytes":"157811833543", "writeBytes":"0", "writeSpeed":"0"]
    let check = meter.update(event, operation: .update, at: start + .seconds(1))
    #expect(check.fraction == 0 && check.detail == "0 B / 157.81 GB")
    event["writeBytes"] = "190000000"
    let next = meter.update(event, operation: .update, at: start + .seconds(3))
    #expect(next.rates == "校验 95.00 MB/s")
    #expect(next.elapsed(at: start + .seconds(3)) == "00:02")
    #expect(next.detail == "190.00 MB / 157.81 GB")
    event["writeBytes"] = "1000"
    event.removeValue(forKey: "writeSpeed")
    #expect(meter.update(event, operation: .update, at: start + .seconds(4)).rates == nil)
    event["writeBytes"] = event["totalWriteBytes"]
    event["percent"] = 100
    let waiting = meter.update(event, operation: .update, at: start + .seconds(5))
    #expect(waiting.title == "正在等待官方确认更新结果" && waiting.rates == nil)
    let confirmed = meter.update(["status":"success"], operation: .update, at: start + .seconds(6))
    #expect(confirmed.title == "正在确认更新结果" && confirmed.fraction == nil)
  }

  @Test func localReviewMeasuresActualElapsedTimeAndExpiresWithoutCallbacks() {
    let start = ContinuousClock.now
    var meter = OfficialProgressTracker()
    let first = meter.review(processed: 0, total: 300_000_000, at: start)
    #expect(first.rates == nil)
    let reading = meter.review(processed: 26_000_000, total: 300_000_000, at: start + .milliseconds(250))
    #expect(reading.rates == "复核 104.00 MB/s")
    #expect(reading.liveDetail(at: start + .seconds(8)) == "7 秒未收到新进度")
  }
}
