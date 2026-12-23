import SwiftUI

struct AimView: View {
    @ObservedObject var viewModel: BrainViewModel
    @ObservedObject var settings: AimSettingsStore
    @AppStorage("aim.showFov") private var showFov = true

    init(viewModel: BrainViewModel) {
        _viewModel = ObservedObject(wrappedValue: viewModel)
        _settings = ObservedObject(wrappedValue: viewModel.aimSettings)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    preview
                        .aspectRatio(1, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .listRowInsets(EdgeInsets())
                } header: {
                    HStack {
                        Text("回显")
                        Spacer()
                        Toggle("显示 FOV", isOn: $showFov)
                            .font(.footnote)
                            .textCase(nil)
                    }
                }

                Section("输入边长") {
                    Picker("输入边长", selection: inputSizeBinding) {
                        ForEach(InputSizeStore.options, id: \.self) { size in
                            Text("\(size)").tag(size)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                Section("参数") {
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

                Section("自瞄参数") {
                    Button("恢复默认") {
                        settings.resetToDefaults()
                    }

                    Picker("区域", selection: $settings.zone) {
                        Text("头").tag(0)
                        Text("胸").tag(1)
                        Text("中心").tag(2)
                    }
                    .pickerStyle(.segmented)

                    sliderRow("强度", value: $settings.strength, range: 0...1)
                    sliderRow("FOV", value: $settings.fovRadiusPx, range: 50...600, digits: 0, suffix: "px")

                    Picker("优先级", selection: $settings.priority) {
                        Text("最近").tag(0)
                        Text("最大").tag(1)
                        Text("最确定").tag(2)
                    }
                    .pickerStyle(.segmented)

                    Toggle("看人让路", isOn: $settings.yieldWhileLooking)

                    Picker("落点后", selection: $settings.afterLanding) {
                        Text("继续跟").tag(0)
                        Text("松手").tag(1)
                    }
                    .pickerStyle(.segmented)

                    Picker("换锁", selection: $settings.switching) {
                        Text("粘").tag(0)
                        Text("平衡").tag(1)
                        Text("快").tag(2)
                    }
                    .pickerStyle(.segmented)

                    sliderRow("锚点 X", value: $settings.anchorXFraction, range: 0.5...0.9)
                    sliderRow("锚点 Y", value: $settings.anchorYFraction, range: 0.5...0.9)
                    sliderRow("锚点半径", value: $settings.anchorRadiusPx, range: 100...600, digits: 0, suffix: "px")
                    sliderRow(
                        "最大手指速度",
                        value: $settings.maxFingerSpeedPxS,
                        range: 1000...6000,
                        digits: 0,
                        suffix: "px/s"
                    )
                    sliderRow("deadzone 下限", value: $settings.deadzoneMinPx, range: 0...10, suffix: "px")
                    sliderRow("deadzone 框比例", value: $settings.deadzoneBoxFraction, range: 0...0.2, digits: 3)
                    sliderRow("丢锁等待", value: $settings.lockLossSeconds, range: 0.05...0.5, digits: 2, suffix: "s")
                    sliderRow("换锁比例", value: $settings.switchRatio, range: 0.3...1, digits: 2)
                    sliderRow("换锁保持", value: $settings.switchHoldSeconds, range: 0...0.5, digits: 2, suffix: "s")

                    Toggle("反转上下（Y）", isOn: $settings.invertY)
                    Toggle("反转左右（X）", isOn: $settings.invertX)
                }
            }
            .navigationTitle("自瞄")
        }
    }

    private func sliderRow(
        _ title: String,
        value: Binding<Float>,
        range: ClosedRange<Float>,
        digits: Int = 2,
        suffix: String = ""
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: "%.\(digits)f\(suffix)", value.wrappedValue))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: range)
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
    }

    private var overlayContent: some View {
        GeometryReader { geo in
            let overlay = viewModel.aimOverlay
            let side = CGFloat(max(overlay.side, 1))
            let scale = geo.size.width / side

            ZStack(alignment: .topLeading) {
                detectionBoxes(scale: scale)

                if overlay.screenW > 0 {
                    let cross = previewPoint(overlay.crosshairX, overlay.crosshairY, overlay, scale)

                    if showFov {
                        fovCircle(center: cross, radius: CGFloat(settings.fovRadiusPx) * scale)
                    }
                    crosshair(at: cross)
                    aimPoint(at: previewPoint(overlay.aimX, overlay.aimY, overlay, scale))
                    if overlay.touching {
                        finger(at: previewPoint(overlay.fingerX, overlay.fingerY, overlay, scale))
                    }
                }
            }
        }
    }

    private func fovCircle(center: CGPoint, radius: CGFloat) -> some View {
        ZStack {
            Circle()
                .stroke(
                    Color.white.opacity(0.85),
                    style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                )
                .frame(width: radius * 2, height: radius * 2)
                .position(x: center.x, y: center.y)

            Text("FOV \(Int(settings.fovRadiusPx))")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .position(x: center.x, y: max(center.y - radius - 8, 8))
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
