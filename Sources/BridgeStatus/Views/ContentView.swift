import SwiftUI

struct ContentView: View {
  @ObservedObject var store: StatusStore
  @SceneStorage("selectedStatusSection") private var selection = StatusSection.overview.rawValue

  private var selectedSection: Binding<StatusSection?> {
    Binding(
      get: { StatusSection(rawValue: selection) ?? .overview },
      set: { selection = ($0 ?? .overview).rawValue }
    )
  }

  var body: some View {
    NavigationSplitView {
      List(StatusSection.allCases, selection: selectedSection) { section in
        HStack(spacing: 10) {
          Image(systemName: section.systemImage)
            .foregroundStyle(.secondary)
            .frame(width: 18)

          VStack(alignment: .leading, spacing: 2) {
            Text(section.title)
            Text(section.subtitle)
              .font(.caption)
              .foregroundStyle(.secondary)
          }
        }
        .tag(section)
      }
      .listStyle(.sidebar)
      .navigationTitle("MacGameBridge")
      .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 270)
    } detail: {
      switch StatusSection(rawValue: selection) ?? .overview {
      case .overview:
        OverviewView()
      case .downloadPlan:
        DownloadPlanView(store: store)
      case .environment:
        EnvironmentView(store: store)
      case .roadmap:
        RoadmapView()
      }
    }
    .task {
      if store.report == nil {
        await store.refresh()
      }
    }
  }
}
