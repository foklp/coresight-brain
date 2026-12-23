import SwiftUI

struct AimView: View {
    @ObservedObject var viewModel: BrainViewModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("回显")
                            .font(.headline)
                        preview
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("输入边长")
                            .font(.headline)
                        Picker("输入边长", selection: inputSizeBinding) {
                            ForEach(InputSizeStore.options, id: \.self) { size in
                                Text("\(size)").tag(size)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("参数")
                            .font(.headline)
                        LabeledContent("infer ms", value: "\(viewModel.latestInferMs)")
                        LabeledContent("detections", value: "\(viewModel.detectionCount)")
                    }
                }
                .padding()
            }
            .navigationTitle("自瞄")
        }
    }

    private var inputSizeBinding: Binding<Int> {
        Binding(
            get: { viewModel.inputSize },
            set: { viewModel.setInputSize($0) }
        )
    }

    @ViewBuilder private var preview: some View {
        ZStack {
            Rectangle()
                .fill(Color(white: 0.12))

            if let image = viewModel.latestFrame {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .overlay { detectionBoxes }
                    .clipped()
            } else {
                Text("等待画面…")
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var detectionBoxes: some View {
        GeometryReader { geo in
            let side = CGFloat(max(viewModel.previewInputSize, 1))
            let scale = geo.size.width / side

            ForEach(Array(viewModel.latestDetections.enumerated()), id: \.offset) { _, det in
                let rect = CGRect(
                    x: CGFloat(det.x1) * scale,
                    y: CGFloat(det.y1) * scale,
                    width: CGFloat(det.width) * scale,
                    height: CGFloat(det.height) * scale
                )
                let color = ClassCatalog.color(det.classId)

                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .stroke(color, lineWidth: 1)

                    Text("\(ClassCatalog.name(det.classId)) \(Int((det.score * 100).rounded()))%")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 3)
                        .padding(.vertical, 1)
                        .background(color.opacity(0.85), in: RoundedRectangle(cornerRadius: 3))
                        .offset(y: -12)
                }
                .frame(width: max(rect.width, 1), height: max(rect.height, 1))
                .position(x: rect.midX, y: rect.midY)
            }
        }
    }
}
