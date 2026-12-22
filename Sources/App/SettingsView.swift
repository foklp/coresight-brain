import SwiftUI

struct SettingsView: View {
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
                    Button("导入模型") {}
                        .disabled(true)
                    Text("下一版接入")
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
            .alert("清理缓存", isPresented: $showingResult) {
                Button("好") {}
            } message: {
                Text(resultMessage)
            }
        }
    }

    private func clearCaches() {
        let fileManager = FileManager.default
        let directories = [
            fileManager.temporaryDirectory,
            fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        ]

        do {
            for directory in directories {
                let items = try fileManager.contentsOfDirectory(
                    at: directory,
                    includingPropertiesForKeys: nil
                )
                for item in items {
                    try fileManager.removeItem(at: item)
                }
            }
            resultMessage = "已清理 tmp 和 Caches。"
        } catch {
            resultMessage = "清理失败：\(error.localizedDescription)"
        }
        showingResult = true
    }
}
