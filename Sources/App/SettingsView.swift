import SwiftUI
import UIKit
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
                    Text("选择器里找不到 .onnx 时，可用「文件」App 把它拷到「我的 iPhone → 核视·脑端」再回到这里。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    LabeledContent("引擎", value: viewModel.engineSummary)
                    if let error = viewModel.engineError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("标定") {
                    Button("重置标定", action: resetCalibration)
                    Text("学到的 gain / delay 会自动保存，供下次启动热身；重置后回到出厂先验。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("存储") {
                    Button("清理缓存", role: .destructive, action: clearCaches)
                }

                Section("关于") {
                    LabeledContent("版本", value: versionText)
                }
            }
            .navigationTitle("设置")
            .sheet(isPresented: $showingImporter) {
                ModelDocumentPicker(
                    onPick: { url in
                        showingImporter = false
                        importModel(at: url)
                    },
                    onCancel: { showingImporter = false }
                )
            }
            .alert("模型", isPresented: $showingResult) {
                Button("好") {}
            } message: {
                Text(resultMessage)
            }
        }
    }

    private func importModel(at url: URL) {
        do {
            try viewModel.importModel(from: url)
            resultMessage = "已导入 \(viewModel.modelInfo?.fileName ?? url.lastPathComponent)"
        } catch {
            resultMessage = "导入失败：\(error.localizedDescription)"
        }
        showingResult = true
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

    private func resetCalibration() {
        viewModel.resetCalibration()
        resultMessage = "已重置标定，下次瞄准会重新学习相机响应。"
        showingResult = true
    }

    private func clearCaches() {
        resultMessage = viewModel.cleanupTemporaryFiles()
        showingResult = true
    }
}

/// 系统文档选择器：`asCopy: true` 会把选中的文件复制到 App 的临时目录，
/// 不依赖安全作用域授权，也就不受 .onnx 这类无类型声明文件的影响。
struct ModelDocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.data, .item],
            asCopy: true
        )
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onCancel: onCancel)
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: (URL) -> Void
        private let onCancel: () -> Void

        init(onPick: @escaping (URL) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(
            _ controller: UIDocumentPickerViewController,
            didPickDocumentsAt urls: [URL]
        ) {
            guard let url = urls.first else {
                onCancel()
                return
            }
            onPick(url)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}
