import Foundation
import SwiftUI

@MainActor
struct PlayerView: View {
    private static let rates: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]

    let presentation: PlayerPresentation
    @StateObject private var viewModel: PlayerViewModel

    init(
        presentation: PlayerPresentation,
        controller: any PlaybackControlling,
        startsPlayback: Bool = true
    ) {
        self.presentation = presentation
        _viewModel = StateObject(
            wrappedValue: PlayerViewModel(
                presentation: presentation,
                controller: controller,
                startsPlayback: startsPlayback
            )
        )
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.tint)

                Text(viewModel.snapshot.title ?? presentation.title)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)

                Text(phaseText(viewModel.snapshot.phase))
                    .font(.subheadline)
                    .foregroundStyle(phaseColor)

                if !viewModel.isAvailable {
                    Text("播放器暂不可用")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                }

                if isBuffering {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("缓冲中")
                    }
                }

                VStack(spacing: 8) {
                    Slider(
                        value: Binding(
                            get: { sliderValue },
                            set: { viewModel.seek(to: $0) }
                        ),
                        in: 0...sliderUpperBound
                    )
                    .disabled(!canSeek)

                    HStack {
                        Text(formatTime(viewModel.snapshot.currentTime))
                        Spacer()
                        Text(formatTime(viewModel.snapshot.duration ?? 0))
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }

                HStack(spacing: 24) {
                    Button(seekBackwardTitle) {
                        viewModel.seek(by: -viewModel.seekStep)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canSeek)

                    Button(playButtonTitle) {
                        viewModel.togglePlayback()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canControlPlayback)

                    Button(seekForwardTitle) {
                        viewModel.seek(by: viewModel.seekStep)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canSeek)
                }

                HStack {
                    Text("倍速")
                        .font(.subheadline)

                    Picker(
                        "倍速",
                        selection: Binding(
                            get: { viewModel.snapshot.rate },
                            set: { viewModel.setRate($0) }
                        )
                    ) {
                        ForEach(Self.rates, id: \.self) { rate in
                            Text(rateLabel(rate)).tag(rate)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(!canControlPlayback)
                }

                if !viewModel.snapshot.supportsSeeking {
                    Text("当前音频流不支持跳转")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                }

                if case .failed(let failure) = viewModel.snapshot.phase {
                    Text(failure.displayMessage)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }

                if case .ended = viewModel.snapshot.phase {
                    Text("播放已结束")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .navigationTitle("播放器")
        .onAppear {
            viewModel.start()
        }
        .onDisappear {
            viewModel.detach()
        }
    }

    private var phaseColor: Color {
        switch viewModel.snapshot.phase {
        case .failed:
            return .red
        case .playing:
            return .green
        default:
            return .secondary
        }
    }

    private var canControlPlayback: Bool {
        switch viewModel.snapshot.phase {
        case .idle, .failed:
            return false
        default:
            return true
        }
    }

    private var canSeek: Bool {
        guard
            viewModel.snapshot.supportsSeeking,
            let duration = viewModel.snapshot.duration,
            duration > 0
        else {
            return false
        }
        switch viewModel.snapshot.phase {
        case .idle, .loading, .failed:
            return false
        default:
            return true
        }
    }

    private var sliderUpperBound: Double {
        max(viewModel.snapshot.duration ?? 0, 1)
    }

    private var sliderValue: Double {
        min(max(viewModel.snapshot.currentTime, 0), sliderUpperBound)
    }

    private var isBuffering: Bool {
        if case .buffering = viewModel.snapshot.phase {
            return true
        }
        return false
    }

    private var playButtonTitle: String {
        switch viewModel.snapshot.phase {
        case .playing, .buffering:
            return "暂停"
        default:
            return "播放"
        }
    }

    private var seekStepSeconds: Int {
        max(1, Int(viewModel.seekStep.rounded()))
    }

    private var seekBackwardTitle: String {
        "-\(seekStepSeconds)s"
    }

    private var seekForwardTitle: String {
        "+\(seekStepSeconds)s"
    }

    private func phaseText(_ phase: PlaybackPhase) -> String {
        switch phase {
        case .idle:
            return "未开始"
        case .loading:
            return "加载中"
        case .buffering:
            return "缓冲中"
        case .playing:
            return "播放中"
        case .paused:
            return "已暂停"
        case .ended:
            return "已结束"
        case .failed:
            return "播放失败"
        }
    }

    private func formatTime(_ time: TimeInterval) -> String {
        let totalSeconds = max(0, Int(time.rounded()))
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }

    private func rateLabel(_ rate: Double) -> String {
        if rate == rate.rounded() {
            return String(format: "%.1fx", rate)
        }
        return String(format: "%.2fx", rate)
    }
}
