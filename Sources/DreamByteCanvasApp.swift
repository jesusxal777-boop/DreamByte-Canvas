import SwiftUI

@main
struct DreamByteCanvasApp: App {
    var body: some Scene {
        WindowGroup {
            CanvasHomeView()
                .preferredColorScheme(.dark)
        }
    }
}

private struct BrushStroke: Identifiable {
    let id = UUID()
    var points: [CGPoint]
    var color: Color
    var width: CGFloat

    var path: Path {
        var result = Path()
        guard let first = points.first else { return result }
        result.move(to: first)
        if points.count == 1 {
            result.addLine(to: CGPoint(x: first.x + 0.1, y: first.y + 0.1))
        } else {
            for point in points.dropFirst() { result.addLine(to: point) }
        }
        return result
    }
}

private enum CanvasTool: String, CaseIterable {
    case brush = "Brush"
    case eraser = "Eraser"
}

private enum InterfaceStyle: String, CaseIterable, Identifiable {
    case classic = "Classic"
    case hybrid = "Hybrid"
    case liquid = "Liquid"

    var id: String { rawValue }
}

struct CanvasHomeView: View {
    @State private var strokes: [BrushStroke] = []
    @State private var activeStroke: BrushStroke?
    @State private var undoStack: [[BrushStroke]] = []
    @State private var redoStack: [[BrushStroke]] = []
    @State private var selectedTool: CanvasTool = .brush
    @State private var selectedColor: Color = Color(red: 0.18, green: 0.55, blue: 1.0)
    @State private var brushSize: Double = 8
    @State private var interfaceStyle: InterfaceStyle = .liquid
    @State private var showAppearance = false
    @State private var exportData: Data?

    private let ink = Color(red: 0.18, green: 0.55, blue: 1.0)
    private let panel = Color(red: 0.035, green: 0.065, blue: 0.12)

    var body: some View {
        VStack(spacing: 0) {
            topBar
            HStack(spacing: 14) {
                toolRail
                artworkArea
                inspector
            }
            .padding(14)
        }
        .background(
            LinearGradient(colors: [Color(red: 0.025, green: 0.045, blue: 0.085), Color(red: 0.015, green: 0.025, blue: 0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .sheet(isPresented: $showAppearance) { appearanceSheet }
        .sheet(item: ExportPayload.initOptional(exportData)) { payload in
            ShareSheet(items: [payload.data])
                .presentationDetents([.medium, .large])
        }
        .tint(ink)
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11).fill(ink.opacity(0.18))
                Image(systemName: "paintbrush.pointed.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(.cyan)
            }
            .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 1) {
                Text("DreamByte Canvas").font(.headline.weight(.semibold))
                Text("DIGITAL ART STUDIO").font(.system(size: 9, weight: .bold, design: .rounded)).tracking(2).foregroundStyle(.cyan.opacity(0.8))
            }
            Spacer()
            Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(undoStack.isEmpty)
            Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(redoStack.isEmpty)
            Button { showAppearance = true } label: { Image(systemName: "slider.horizontal.3") }
            Button { exportArtwork() } label: {
                Label("Export PNG", systemImage: "square.and.arrow.up")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.07)).frame(height: 1) }
    }

    private var toolRail: some View {
        VStack(spacing: 12) {
            toolButton("paintbrush.pointed.fill", tool: .brush)
            toolButton("eraser.fill", tool: .eraser)
            Divider().overlay(.white.opacity(0.15)).padding(.horizontal, 5)
            Button { selectedColor = .white; selectedTool = .brush } label: { Circle().fill(.white).frame(width: 25, height: 25).padding(7).background(Circle().fill(.white.opacity(0.08))) }
            Button { selectedColor = ink; selectedTool = .brush } label: { Circle().fill(ink).frame(width: 25, height: 25).padding(7).background(Circle().fill(.white.opacity(0.08))) }
            Button { selectedColor = .cyan; selectedTool = .brush } label: { Circle().fill(.cyan).frame(width: 25, height: 25).padding(7).background(Circle().fill(.white.opacity(0.08))) }
            Spacer()
            Button { clearCanvas() } label: { Image(systemName: "trash").foregroundStyle(.red.opacity(0.9)).frame(width: 42, height: 42) }
        }
        .padding(9)
        .frame(width: 62)
        .background(panel.opacity(0.9), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.08)))
    }

    private func toolButton(_ symbol: String, tool: CanvasTool) -> some View {
        Button { selectedTool = tool } label: {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(selectedTool == tool ? .white : .white.opacity(0.65))
                .frame(width: 42, height: 42)
                .background(selectedTool == tool ? ink.opacity(0.8) : .white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var artworkArea: some View {
        GeometryReader { proxy in
            ZStack {
                RoundedRectangle(cornerRadius: 15).fill(Color(red: 0.12, green: 0.15, blue: 0.2))
                Canvas { context, size in
                    let rect = CGRect(origin: .zero, size: size)
                    context.fill(Path(rect), with: .color(.white))
                    for stroke in strokes {
                        context.stroke(stroke.path, with: .color(stroke.color), style: StrokeStyle(lineWidth: stroke.width, lineCap: .round, lineJoin: .round))
                    }
                    if let activeStroke {
                        context.stroke(activeStroke.path, with: .color(activeStroke.color), style: StrokeStyle(lineWidth: activeStroke.width, lineCap: .round, lineJoin: .round))
                    }
                }
                .padding(10)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if activeStroke == nil {
                                undoStack.append(strokes)
                                redoStack.removeAll()
                                let color = selectedTool == .eraser ? Color.white : selectedColor
                                activeStroke = BrushStroke(points: [value.location], color: color, width: selectedTool == .eraser ? brushSize * 2.8 : brushSize)
                            } else {
                                activeStroke?.points.append(value.location)
                            }
                        }
                        .onEnded { _ in
                            if let activeStroke { strokes.append(activeStroke) }
                            activeStroke = nil
                        }
                )
                VStack {
                    HStack {
                        Text("UNTITLED CANVAS").font(.system(size: 9, weight: .bold, design: .rounded)).tracking(1.5)
                        Spacer()
                        Circle().fill(.green).frame(width: 6, height: 6)
                        Text("Ready").font(.caption2)
                    }
                    .foregroundStyle(.black.opacity(0.4))
                    Spacer()
                    if strokes.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "scribble.variable").font(.system(size: 34, weight: .light))
                            Text("Start creating").font(.headline)
                            Text("Draw anywhere on the canvas").font(.caption)
                        }
                        .foregroundStyle(.black.opacity(0.25))
                        .allowsHitTesting(false)
                    }
                }
                .padding(24)
                .allowsHitTesting(false)
            }
            .padding(10)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(panel, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.08)))
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("BRUSH SETTINGS").font(.system(size: 10, weight: .bold, design: .rounded)).tracking(1.4).foregroundStyle(.cyan)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Size")
                    Spacer()
                    Text("\(Int(brushSize)) px").monospacedDigit().foregroundStyle(.white.opacity(0.6))
                }.font(.subheadline)
                Slider(value: $brushSize, in: 1...48)
            }
            Divider().overlay(.white.opacity(0.12))
            Text("COLOR").font(.system(size: 10, weight: .bold, design: .rounded)).tracking(1.4).foregroundStyle(.cyan)
            ColorPicker("Selected color", selection: $selectedColor, supportsOpacity: false).font(.caption)
            RoundedRectangle(cornerRadius: 12)
                .fill(selectedColor)
                .frame(height: 42)
                .overlay(Text("ACTIVE COLOR").font(.system(size: 9, weight: .bold, design: .rounded)).tracking(1).foregroundStyle(.black.opacity(0.65)))
            Divider().overlay(.white.opacity(0.12))
            Text("DOCUMENT").font(.system(size: 10, weight: .bold, design: .rounded)).tracking(1.4).foregroundStyle(.cyan)
            Label("Freeform canvas", systemImage: "rectangle.dashed").font(.caption)
            Label("\(strokes.count) strokes", systemImage: "scribble").font(.caption).foregroundStyle(.white.opacity(0.65))
            Spacer()
            Text("DREAMBYTE STUDIOS").font(.system(size: 8, weight: .bold, design: .rounded)).tracking(1.2).foregroundStyle(.white.opacity(0.3))
        }
        .padding(16)
        .frame(width: 205)
        .background(panel.opacity(0.9), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.08)))
    }

    private var appearanceSheet: some View {
        NavigationStack {
            Form {
                Section("Interface material") {
                    Picker("Appearance", selection: $interfaceStyle) {
                        ForEach(InterfaceStyle.allCases) { style in Text(style.rawValue).tag(style) }
                    }
                    .pickerStyle(.segmented)
                    Text(appearanceDescription).font(.footnote).foregroundStyle(.secondary)
                }
                Section("About") {
                    LabeledContent("Product", value: "DreamByte Canvas")
                    LabeledContent("Studio", value: "DreamByte Studios")
                    LabeledContent("Minimum OS", value: "iPadOS 18")
                }
            }
            .navigationTitle("Appearance")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showAppearance = false } } }
        }
        .presentationDetents([.medium])
    }

    private var appearanceDescription: String {
        switch interfaceStyle {
        case .classic: return "Opaque panels with a clean, traditional studio layout."
        case .hybrid: return "A balance of solid surfaces and translucent panels."
        case .liquid: return "Translucent system materials with a glass-inspired finish. Native glass effects will be refined on supported OS versions."
        }
    }

    private func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(strokes)
        strokes = previous
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(strokes)
        strokes = next
    }

    private func clearCanvas() {
        guard !strokes.isEmpty else { return }
        undoStack.append(strokes)
        redoStack.removeAll()
        strokes.removeAll()
    }

    private func exportArtwork() {
        let renderer = ImageRenderer(content:
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
                for stroke in strokes {
                    context.stroke(stroke.path, with: .color(stroke.color), style: StrokeStyle(lineWidth: stroke.width, lineCap: .round, lineJoin: .round))
                }
            }
            .frame(width: 1600, height: 1200)
        )
        renderer.scale = 1
        exportData = renderer.uiImage?.pngData()
    }
}

private struct ExportPayload: Identifiable {
    let id = UUID()
    let data: Data
    static func initOptional(_ data: Data?) -> ExportPayload? {
        guard let data else { return nil }
        return ExportPayload(data: data)
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
