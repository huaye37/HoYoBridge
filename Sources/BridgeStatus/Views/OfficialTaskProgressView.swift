import SwiftUI

struct OfficialTaskProgressView: View {
  let progress: OfficialTaskProgress
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    if progress.phaseStart != nil {
      TimelineView(.periodic(from: .now, by: 1)) { _ in
        content(at: .now)
      }
    } else {
      content(at: .now)
    }
  }

  private func content(at now: ContinuousClock.Instant) -> some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        Text(progress.title).font(.system(size: 16, weight: .semibold))
        if let elapsed = progress.elapsed(at: now) {
          Label(elapsed, systemImage: "clock")
            .font(.system(size: 12, weight: .medium)).monospacedDigit()
            .foregroundStyle(.white.opacity(0.8))
            .accessibilityLabel("本阶段用时 \(elapsed)")
        }
        Spacer(minLength: 0)
        if let percent = progress.percentText {
          Text(percent).font(.system(size: 16, weight: .semibold)).monospacedDigit()
        }
      }
      ProgressView(value: progress.fraction, total: 1)
        .progressViewStyle(.linear)
        .tint(.white)
        .controlSize(.regular)
        .accessibilityLabel(progress.title)
        .animation(reduceMotion ? nil : .linear(duration: 0.25), value: progress.fraction)
      if progress.detail != nil || progress.phaseStart != nil {
        HStack(spacing: 8) {
          if let detail = progress.detail { Text(detail) }
          Spacer(minLength: 0)
          if let live = progress.liveDetail(at: now) { Text(live) }
        }
        .frame(minHeight: 16)
        .font(.system(size: 13)).monospacedDigit()
        .foregroundStyle(.white.opacity(0.95)).lineLimit(1).minimumScaleFactor(0.8)
      }
    }
    .foregroundStyle(.white)
  }
}
