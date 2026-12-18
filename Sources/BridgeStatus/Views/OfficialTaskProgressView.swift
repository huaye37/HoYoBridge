import SwiftUI

struct OfficialTaskProgressView: View {
  let progress: OfficialTaskProgress

  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        Text(progress.title).font(.system(size: 16, weight: .semibold))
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
      if let detail = progress.detail {
        Text(detail).font(.system(size: 13)).monospacedDigit()
          .foregroundStyle(.white.opacity(0.9)).lineLimit(1).minimumScaleFactor(0.8)
      }
    }
    .foregroundStyle(.white)
  }
}
