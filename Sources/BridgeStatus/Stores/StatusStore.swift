import BridgeCore
import Foundation

@MainActor
final class StatusStore: ObservableObject {
  @Published private(set) var report: CapabilityReport?
  @Published private(set) var isRefreshing = false

  func refresh() async {
    guard !isRefreshing else { return }
    isRefreshing = true
    let captured = await Task.detached(priority: .userInitiated) {
      SystemProbe().capture()
    }.value
    report = captured
    isRefreshing = false
  }
}
