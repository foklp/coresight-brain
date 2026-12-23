import SwiftUI

struct HomeView: View {
    @ObservedObject var viewModel: BrainViewModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button(action: viewModel.toggleListening) {
                        Label(
                            viewModel.isListening ? "停止监听" : "开始监听",
                            systemImage: viewModel.isListening ? "stop.circle.fill" : "play.circle.fill"
                        )
                    }
                }

                Section("连接") {
                    LabeledContent("监听状态", value: viewModel.listenerStatus)
                    LabeledContent("本机 IP", value: viewModel.localIP)
                    LabeledContent("端口", value: "\(viewModel.port)")
                    LabeledContent("客户端", value: viewModel.clientDescription)
                }

                Section("推理") {
                    LabeledContent("引擎", value: viewModel.engineSummary)
                    LabeledContent("输入边长", value: "\(viewModel.inputSize)")
                    LabeledContent("infer ms", value: "\(viewModel.latestInferMs)")
                    LabeledContent("detections", value: "\(viewModel.detectionCount)")
                    if let error = viewModel.engineError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("接收") {
                    LabeledContent("已收帧数", value: "\(viewModel.receivedFrameCount)")
                    LabeledContent("帧率", value: String(format: "%.1f FPS", viewModel.framesPerSecond))
                    LabeledContent(
                        "最近 seq",
                        value: viewModel.latestSequence.map { "\($0)" } ?? "—"
                    )
                    LabeledContent("最近帧字节数", value: "\(viewModel.latestFrameByteCount)")
                    LabeledContent(
                        "captureTsMs",
                        value: viewModel.latestCaptureTsMs.map { "\($0)" } ?? "—"
                    )
                }
            }
            .navigationTitle("主页")
        }
    }
}
