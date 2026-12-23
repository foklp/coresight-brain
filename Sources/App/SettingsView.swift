import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var viewModel: BrainViewModel

    @State private var showingImporter = false
    @State private var showingResult = false
    @State private var resultMessage = ""

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "未知"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "未知"
        return "\(version) (\(build))"
    }

    /// .onnx 在系统里没有类型声明，按扩展名造出来的动态 UTType 会让选择器把文件灰掉，
    /// 所以这里放开到「所有文件」，格式校验交给 ModelStore。
    private var modelTypes: [UTType] {
        [.data, .item]
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("模型") {
                    if let info = viewModel.modelInfo {
                        LabeledContent("文件", value: info.fileName)
                        LabeledContent("大小", value: info.sizeText)
                        LabeledContent("修改时间", value: info.modifiedText)
                        Button("删除模型", role: .destructive, action: deleteModel)
                    } else {
                        Text("未导入模型")
                            .foregroundStyle(.secondary)
                    }

                    Button("导入模型") { showingImporter = true }

                    LabeledContent("引擎", value: viewModel.engineSummary)
                    if let error = viewModel.engineError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("存储") {
                    Button("清理缓存", role: .destructive, action: clearCaches)
                }

                Section("关于") {
                    LabeledContent("版本", value: versionText)
                }
            }
            .navigationTitle("设置")
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: modelTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    do {
                        try viewModel.importModel(from: url)
                        resultMessage = "已导入 \(viewModel.modelInfo?.fileName ?? url.lastPathComponent)"
                    } catch {
                        resultMessage = "导入失败：\(error.localizedDescription)"
                    }
                case .failure(let error):
                    resultMessage = "导入失败：\(error.localizedDescription)"
                }
                showingResult = true
            }
            .alert("模型", isPresented: $showingResult) {
                Button("好") {}
            } message: {
                Text(resultMessage)
            }
        }
    }

    private func deleteModel() {
        do {
            try viewModel.deleteModel()
            resultMessage = "已删除当前模型。"
        } catch {
            resultMessage = "删除失败：\(error.localizedDescription)"
        }
        showingResult = true
    }

    private func clearCaches() {
        resultMessage = viewModel.cleanupTemporaryFiles()
        showingResult = true
    }
}
