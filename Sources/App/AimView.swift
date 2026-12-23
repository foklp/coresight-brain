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
                        LabeledContent("targetId", value: "\(viewModel.aimOverlay.targetId)")
                        LabeledContent(
                            "error",
                            value: String(
                                format: "%.1f, %.1f",
                                viewModel.aimOverlay.errorX,
                                viewModel.aimOverlay.errorY
                            )
                        )
                        LabeledContent("deadzone", value: String(format: "%.1f", viewModel.aimOverlay.deadzone))
                        LabeledContent("stability", value: String(format: "%.2f", viewModel.aimOverlay.stability))
                        LabeledContent(
                            "gain",
                            value: String(
                                format: "%.2f / %.2f",
                                viewModel.aimOverlay.gainX,
                                viewModel.aimOverlay.gainY
                            )
                        )
                        LabeledContent("delay ms", value: String(format: "%.0f", viewModel.aimOverlay.delayMs))
                        LabeledContent("shiftQ", value: String(format: "%.2f", viewModel.aimOverlay.shiftQ))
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
                    .overlay { overlayContent }
                    .clipped()
            } else {
                Text("等待画面…")
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var overlayContent: some View {
        GeometryReader { geo in
            let overlay = viewModel.aimOverlay
            let side = CGFloat(max(overlay.side, 1))
            let scale = geo.size.width / side

            ZStack(alignment: .topLeading) {
                detectionBoxes(scale: scale)

                if overlay.screenW > 0 {
                    crosshair(at: previewPoint(overlay.crosshairX, overlay.crosshairY, overlay, scale))
                    aimPoint(at: previewPoint(overlay.aimX, overlay.aimY, overlay, scale))
                    if overlay.touching {
                        finger(at: previewPoint(overlay.fingerX, overlay.fingerY, overlay, scale))
                    }
                }
            }
        }
    }

    /// 屏幕像素 -> 回显坐标（回显画的是 ROI）。
    private func previewPoint(
        _ x: Float,
        _ y: Float,
        _ overlay: AimOverlay,
        _ scale: CGFloat
    ) -> CGPoint {
        CGPoint(
            x: CGFloat(x - overlay.roiX) * scale,
            y: CGFloat(y - overlay.roiY) * scale
        )
    }

    private func detectionBoxes(scale: CGFloat) -> some View {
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

    private func crosshair(at point: CGPoint) -> some View {
        Path { path in
            path.move(to: CGPoint(x: point.x - 7, y: point.y))
            path.addLine(to: CGPoint(x: point.x + 7, y: point.y))
            path.move(to: CGPoint(x: point.x, y: point.y - 7))
            path.addLine(to: CGPoint(x: point.x, y: point.y + 7))
        }
        .stroke(Color.white.opacity(0.9), lineWidth: 1)
    }

    private func aimPoint(at point: CGPoint) -> some View {
        Path { path in
            path.move(to: CGPoint(x: point.x - 5, y: point.y))
            path.addLine(to: CGPoint(x: point.x + 5, y: point.y))
            path.move(to: CGPoint(x: point.x, y: point.y - 5))
            path.addLine(to: CGPoint(x: point.x, y: point.y + 5))
        }
        .stroke(Color.green, lineWidth: 1)
    }

    private func finger(at point: CGPoint) -> some View {
        Circle()
            .fill(Color.cyan.opacity(0.25))
            .overlay(Circle().stroke(Color.cyan, lineWidth: 1))
            .frame(width: 16, height: 16)
            .position(x: point.x, y: point.y)
    }
}
