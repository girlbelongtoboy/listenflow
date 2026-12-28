import Foundation
import SwiftUI

@MainActor
struct SearchInputView: View {
    @StateObject private var model: SearchFlowModel
    private let playbackController: any PlaybackControlling

    init(dependencies: AppDependencies) {
        self.playbackController = dependencies.playbackController
        _model = StateObject(
            wrappedValue: SearchFlowModel(
                searchProvider: dependencies.searchProvider,
                resolver: dependencies.resolver
            )
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("搜索频道/视频或粘贴公开链接")
                    .font(.headline)

                TextField("搜索频道/视频", text: $model.inputText)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                HStack {
                    Button("搜索频道/视频") {
                        model.search()
                    }
                    .buttonStyle(.borderedProminent)

                    Button("粘贴链接") {
                        model.pasteFixtureLink()
                    }
                    .buttonStyle(.bordered)
                }

                if isLinkInput {
                    Button("播放") {
                        model.playPastedLink()
                    }
                    .buttonStyle(.borderedProminent)
                }

                if let statusMessage = model.statusMessage {
                    Text(statusMessage)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                stateContent

                Text("当前为静态模拟界面，未连接真实服务")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
            }
            .padding()
        }
        .navigationTitle("ListenFlow")
        .navigationDestination(isPresented: resultsPresented) {
            SearchResultsView(model: model)
        }
        .navigationDestination(isPresented: channelPresented) {
            ChannelItemsView(model: model)
        }
        .navigationDestination(isPresented: playerPresented) {
            if case .resolved(let presentation) = model.resolveState {
                PlayerView(
                    presentation: presentation,
                    controller: playbackController
                )
            }
        }
    }

    @ViewBuilder
    private var stateContent: some View {
        switch model.searchState {
        case .idle:
            EmptyView()
        case .loading:
            HStack(spacing: 8) {
                ProgressView()
                Text("正在加载搜索结果")
            }
        case .loaded:
            EmptyView()
        case .empty:
            Text("没有找到相关结果")
                .foregroundStyle(.secondary)
        case .failed(let error):
            Text(error.displayMessage)
                .foregroundStyle(.red)
        }

        if case .loading = model.channelState {
            HStack(spacing: 8) {
                ProgressView()
                Text("正在加载频道内容")
            }
        }

        if case .empty = model.channelState {
            Text("该频道暂无可播放内容")
                .foregroundStyle(.secondary)
        }

        if case .failed(let error) = model.channelState {
            Text(error.displayMessage)
                .foregroundStyle(.red)
        }

        if case .loading = model.resolveState {
            HStack(spacing: 8) {
                ProgressView()
                Text("正在准备播放状态")
            }
        }

        if case .failed(let error) = model.resolveState {
            Text(error.displayMessage)
                .foregroundStyle(.red)
        }

        if isSearchOrResolveLoading {
            Button("取消") {
                model.cancel()
            }
            .buttonStyle(.bordered)
        }
    }

    private var isLinkInput: Bool {
        let normalized = model.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(string: normalized)?.scheme != nil
    }

    private var isSearchOrResolveLoading: Bool {
        if case .loading = model.searchState {
            return true
        }
        if case .loading = model.channelState {
            return true
        }
        if case .loading = model.resolveState {
            return true
        }
        return model.isLoadingMore
    }

    private var resultsPresented: Binding<Bool> {
        Binding(
            get: {
                if case .loaded = model.searchState {
                    return true
                }
                return false
            },
            set: { isPresented in
                if !isPresented {
                    model.dismissSearchResults()
                }
            }
        )
    }

    private var channelPresented: Binding<Bool> {
        Binding(
            get: {
                if case .loaded = model.channelState {
                    return true
                }
                return false
            },
            set: { isPresented in
                if !isPresented {
                    model.dismissChannel()
                }
            }
        )
    }

    private var playerPresented: Binding<Bool> {
        Binding(
            get: {
                if case .resolved = model.resolveState {
                    return true
                }
                return false
            },
            set: { isPresented in
                if !isPresented {
                    model.dismissPlayer()
                }
            }
        )
    }
}
