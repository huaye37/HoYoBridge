import SwiftUI

struct ContentView: View {
  @ObservedObject var store: StatusStore
  @ObservedObject var library: GameLibraryStore
  @ObservedObject var launcher: GameLaunchService
  @ObservedObject var installer: GameInstallationService
  @ObservedObject var runtimePreparer: RuntimePreparationService
  @ObservedObject var gptkRuntime: GPTKRuntimeService
  @ObservedObject var customLauncher: CustomGameLaunchService
  @State private var selection = SidebarDestination.game(GameLibraryItem.genshinCN.id)

  var body: some View {
    NavigationSplitView {
      List(selection: $selection) {
        Section("游戏库") {
          ForEach(library.games) { game in
            GameSidebarRow(game: game)
              .tag(SidebarDestination.game(game.id))
              .contextMenu {
                if game.profile != .genshinCN {
                  Button("从游戏库移除", role: .destructive) {
                    library.remove(game)
                    selection = .game(GameLibraryItem.genshinCN.id)
                  }
                }
              }
          }

          Button {
            library.addGame()
          } label: {
            Label("添加游戏…", systemImage: "plus")
          }
          .buttonStyle(.plain)
          .foregroundStyle(.secondary)
        }

        Section("工具") {
          ForEach(StatusSection.allCases) { section in
            Label(section.title, systemImage: section.systemImage)
              .tag(SidebarDestination.tool(section))
          }
        }
      }
      .listStyle(.sidebar)
      .navigationTitle("MacGameBridge")
      .navigationSplitViewColumnWidth(min: 220, ideal: 245, max: 290)
    } detail: {
      detail
    }
    .task {
      if store.report == nil {
        await store.refresh()
      }
      launcher.refreshReadiness()
    }
  }

  @ViewBuilder
  private var detail: some View {
    switch selection {
    case .game(let id):
      if let game = library.games.first(where: { $0.id == id }) {
        if game.profile == .genshinCN {
          GameDetailView(
            game: game,
            launcher: launcher,
            installer: installer,
            runtimePreparer: runtimePreparer,
            gptkRuntime: gptkRuntime,
            installLocation: store.installLocation,
            showInstallCenter: {
              selection = .tool(.downloadPlan)
            }
          )
        } else {
          CustomGameDetailView(game: game, launcher: customLauncher)
        }
      } else {
        ContentUnavailableView("未找到游戏", systemImage: "gamecontroller")
      }
    case .tool(let section):
      switch section {
      case .overview:
        OverviewView()
      case .downloadPlan:
        DownloadPlanView(
          store: store,
          launcher: launcher,
          installer: installer,
          runtimePreparer: runtimePreparer
        )
      case .environment:
        EnvironmentView(store: store)
      case .roadmap:
        RoadmapView()
      }
    }
  }
}

private struct GameSidebarRow: View {
  let game: GameLibraryItem

  var body: some View {
    HStack(spacing: 10) {
      RoundedRectangle(cornerRadius: 7)
        .fill(game.isConfigured ? Color.blue.gradient : Color.gray.gradient)
        .frame(width: 32, height: 32)
        .overlay {
          Image(systemName: game.isConfigured ? "sparkles" : "gamecontroller")
            .foregroundStyle(.white)
        }

      VStack(alignment: .leading, spacing: 2) {
        Text(game.title)
          .lineLimit(1)
        Text(game.subtitle)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .padding(.vertical, 2)
  }
}
