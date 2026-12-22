import SwiftUI

struct AimView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("回显")
                            .font(.headline)

                        Rectangle()
                            .fill(Color(white: 0.12))
                            .aspectRatio(1, contentMode: .fit)
                            .overlay {
                                Text("等待画面…")
                                    .foregroundStyle(.white.opacity(0.7))
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("参数")
                            .font(.headline)
                        Text("下一版接入")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding()
            }
            .navigationTitle("自瞄")
        }
    }
}
