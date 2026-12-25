import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ImageIO
import PhotosUI
import CoreImage

@main
struct DreamByteCanvasApp: App {
    var body: some Scene {
        WindowGroup {
            DreamByteRootView()
                .preferredColorScheme(.dark)
        }
    }
}

private enum DBTheme {
    static let navy = Color(red: 0.018, green: 0.035, blue: 0.075)
    static let panel = Color(red: 0.035, green: 0.075, blue: 0.14)
    static let blue = Color(red: 0.12, green: 0.48, blue: 1.0)
    static let ice = Color(red: 0.72, green: 0.91, blue: 1.0)
    static let line = Color.white.opacity(0.10)
}

private enum SurfaceStyle: String, Identifiable {
    case classic = "Flat", hybrid = "Hybrid", liquid = "Liquid Glass"
    var id: String { rawValue }
    static var available: [SurfaceStyle] {
        if #available(iOS 26.0, *) { return [.classic, .hybrid, .liquid] }
        return [.classic, .hybrid]
    }
    var compatibleValue: SurfaceStyle {
        if self == .liquid && !ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)) { return .classic }
        return self
    }
}

private struct DBSurface: View {
    let style: SurfaceStyle
    var cornerRadius: CGFloat = 14
    @ViewBuilder var body: some View {
        if style == .classic {
            RoundedRectangle(cornerRadius: cornerRadius).fill(DBTheme.panel)
        } else if style == .hybrid {
            RoundedRectangle(cornerRadius: cornerRadius).fill(.ultraThinMaterial)
        } else if #available(iOS 26.0, *) {
            RoundedRectangle(cornerRadius: cornerRadius).fill(.clear)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius))
        } else {
            RoundedRectangle(cornerRadius: cornerRadius).fill(DBTheme.panel)
        }
    }
}

private struct DBColor: Codable {
 var r: Double; var g: Double; var b: Double; var a: Double
 var color: Color { Color(red:r,green:g,blue:b).opacity(a) }
 init(_ c: Color) { let u=UIColor(c); var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=1; u.getRed(&r,green:&g,blue:&b,alpha:&a); self.r=Double(r); self.g=Double(g); self.b=Double(b); self.a=Double(a) }
 init(r: Double, g: Double, b: Double, a: Double = 1) { self.r=r; self.g=g; self.b=b; self.a=a }
}

private func rgbaComponents(_ color: Color) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
    let u = UIColor(color)
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
    u.getRed(&r, green: &g, blue: &b, alpha: &a)
    return (r, g, b, a)
}

private func mixedColor(_ first: Color, _ second: Color, fraction: CGFloat) -> Color {
    let a = rgbaComponents(first), b = rgbaComponents(second)
    let f = min(max(fraction, 0), 1)
    return Color(red: Double(a.r + (b.r - a.r) * f),
                 green: Double(a.g + (b.g - a.g) * f),
                 blue: Double(a.b + (b.b - a.b) * f))
}

// MARK: - Brushes

private enum BrushKind: String, CaseIterable, Identifiable {
    case pencil, ink, marker, airbrush, watercolor, charcoal
    var id: String { rawValue }
    var name: String {
        switch self {
        case .pencil: return "Pencil"
        case .ink: return "Ink Pen"
        case .marker: return "Marker"
        case .airbrush: return "Airbrush"
        case .watercolor: return "Watercolor"
        case .charcoal: return "Charcoal"
        }
    }
    var detail: String {
        switch self {
        case .pencil: return "Fine, slightly textured line"
        case .ink: return "Clean, solid line"
        case .marker: return "Wide, flat, translucent"
        case .airbrush: return "Soft spray of dots"
        case .watercolor: return "Wide wash with soft edges"
        case .charcoal: return "Rough, grainy stroke"
        }
    }
    var widthMultiplier: CGFloat {
        switch self {
        case .pencil: return 0.7
        case .ink: return 0.9
        case .marker: return 1.6
        case .airbrush: return 1.4
        case .watercolor: return 1.8
        case .charcoal: return 1.1
        }
    }
    var opacityMultiplier: Double {
        switch self {
        case .pencil: return 0.85
        case .ink: return 1.0
        case .marker: return 0.55
        case .airbrush: return 0.5
        case .watercolor: return 0.35
        case .charcoal: return 0.8
        }
    }
    var lineCap: CGLineCap { self == .marker ? .square : .round }
}

/// Deterministic pseudo-random value in -1...1 from an index, so textured
/// brushes look identical on every redraw.
private func deterministicJitter(_ seed: Int) -> CGFloat {
    let value = sin(Double(seed) * 12.9898) * 43758.5453
    return CGFloat((value - floor(value)) * 2 - 1)
}

private struct Stroke: Identifiable {
    var id = UUID()
    var points: [CGPoint]
    var color: Color
    var width: CGFloat
    var erased: Bool = false
    var opacity: Double = 1
    var brush: BrushKind = .pencil
    var filled: Bool = false

    var path: Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 1 {
            path.addLine(to: CGPoint(x: first.x + 0.2, y: first.y + 0.2))
        } else {
            for point in points.dropFirst() { path.addLine(to: point) }
        }
        if filled { path.closeSubpath() }
        return path
    }

    /// Outline of the stroke used as a clipping silhouette.
    var silhouettePath: Path {
        if filled { return path }
        return path.strokedPath(StrokeStyle(lineWidth: max(width * brush.widthMultiplier, 1),
                                            lineCap: brush.lineCap, lineJoin: .round))
    }
}

/// Draws one stroke into a SwiftUI Canvas graphics context. Coordinates are
/// already in document space (the caller scales the context).
private func drawStroke(_ stroke: Stroke, in context: GraphicsContext) {
    var ctx = context
    ctx.blendMode = stroke.erased ? .clear : .normal
    let baseOpacity = min(max(stroke.opacity, 0), 1)
    if stroke.filled {
        ctx.fill(stroke.path, with: .color(stroke.color.opacity(baseOpacity)))
        return
    }
    let width = max(stroke.width * stroke.brush.widthMultiplier, 0.5)
    let alpha = baseOpacity * stroke.brush.opacityMultiplier
    switch stroke.brush {
    case .airbrush:
        let radius = width * 0.9
        for (index, point) in stroke.points.enumerated() {
            for dot in 0..<3 {
                let seed = index * 7 + dot * 131
                let offset = CGPoint(x: deterministicJitter(seed) * radius,
                                     y: deterministicJitter(seed + 57) * radius)
                let center = CGPoint(x: point.x + offset.x, y: point.y + offset.y)
                let dotRadius = max(width * 0.16, 0.6)
                let rect = CGRect(x: center.x - dotRadius, y: center.y - dotRadius,
                                  width: dotRadius * 2, height: dotRadius * 2)
                ctx.fill(Path(ellipseIn: rect), with: .color(stroke.color.opacity(alpha * 0.16)))
            }
        }
    case .watercolor:
        ctx.stroke(stroke.path, with: .color(stroke.color.opacity(alpha * 0.4)),
                   style: StrokeStyle(lineWidth: width * 1.5, lineCap: .round, lineJoin: .round))
        ctx.stroke(stroke.path, with: .color(stroke.color.opacity(alpha)),
                   style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    case .charcoal:
        ctx.stroke(stroke.path, with: .color(stroke.color.opacity(alpha)),
                   style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        for (index, point) in stroke.points.enumerated() {
            for dot in 0..<2 {
                let seed = index * 11 + dot * 71
                let offset = CGPoint(x: deterministicJitter(seed) * width * 0.55,
                                     y: deterministicJitter(seed + 31) * width * 0.55)
                let center = CGPoint(x: point.x + offset.x, y: point.y + offset.y)
                let dotRadius = max(width * 0.09, 0.5)
                let rect = CGRect(x: center.x - dotRadius, y: center.y - dotRadius,
                                  width: dotRadius * 2, height: dotRadius * 2)
                ctx.fill(Path(ellipseIn: rect), with: .color(stroke.color.opacity(alpha * 0.55)))
            }
        }
    case .pencil:
        ctx.stroke(stroke.path, with: .color(stroke.color.opacity(alpha * 0.45)),
                   style: StrokeStyle(lineWidth: width * 1.35, lineCap: .round, lineJoin: .round))
        ctx.stroke(stroke.path, with: .color(stroke.color.opacity(alpha)),
                   style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    case .ink, .marker:
        ctx.stroke(stroke.path, with: .color(stroke.color.opacity(alpha)),
                   style: StrokeStyle(lineWidth: width, lineCap: stroke.brush.lineCap, lineJoin: .round))
    }
}

private enum DrawingTool: String, CaseIterable {
    case brush = "Brush", smudge = "Smudge", eraser = "Eraser", eyedropper = "Eyedropper"
    var symbol: String {
        switch self {
        case .brush: return "paintbrush.pointed.fill"
        case .smudge: return "hand.draw.fill"
        case .eraser: return "eraser.fill"
        case .eyedropper: return "eyedropper"
        }
    }
}


/// Layer blend modes, Procreate-style. Raw values are stored in the document.
private enum LayerBlendMode: String, CaseIterable, Identifiable {
    case normal, multiply, screen, overlay, darken, lighten
    case colorDodge, colorBurn, softLight, hardLight
    case difference, exclusion, hue, saturation, color, luminosity
    var id: String { rawValue }
    var name: String {
        switch self {
        case .normal: return "Normal"
        case .multiply: return "Multiply"
        case .screen: return "Screen"
        case .overlay: return "Overlay"
        case .darken: return "Darken"
        case .lighten: return "Lighten"
        case .colorDodge: return "Color Dodge"
        case .colorBurn: return "Color Burn"
        case .softLight: return "Soft Light"
        case .hardLight: return "Hard Light"
        case .difference: return "Difference"
        case .exclusion: return "Exclusion"
        case .hue: return "Hue"
        case .saturation: return "Saturation"
        case .color: return "Color"
        case .luminosity: return "Luminosity"
        }
    }
    /// Short badge shown in the layers list, like Procreate's "N".
    var letter: String {
        switch self {
        case .normal: return "N"
        case .multiply: return "M"
        case .screen: return "S"
        case .overlay: return "O"
        case .darken: return "Dk"
        case .lighten: return "Lt"
        case .colorDodge: return "CD"
        case .colorBurn: return "CB"
        case .softLight: return "SL"
        case .hardLight: return "HL"
        case .difference: return "Df"
        case .exclusion: return "Ex"
        case .hue: return "H"
        case .saturation: return "Sa"
        case .color: return "C"
        case .luminosity: return "L"
        }
    }
    var swiftUI: GraphicsContext.BlendMode {
        switch self {
        case .normal: return .normal
        case .multiply: return .multiply
        case .screen: return .screen
        case .overlay: return .overlay
        case .darken: return .darken
        case .lighten: return .lighten
        case .colorDodge: return .colorDodge
        case .colorBurn: return .colorBurn
        case .softLight: return .softLight
        case .hardLight: return .hardLight
        case .difference: return .difference
        case .exclusion: return .exclusion
        case .hue: return .hue
        case .saturation: return .saturation
        case .color: return .color
        case .luminosity: return .luminosity
        }
    }
    var cg: CGBlendMode {
        switch self {
        case .normal: return .normal
        case .multiply: return .multiply
        case .screen: return .screen
        case .overlay: return .overlay
        case .darken: return .darken
        case .lighten: return .lighten
        case .colorDodge: return .colorDodge
        case .colorBurn: return .colorBurn
        case .softLight: return .softLight
        case .hardLight: return .hardLight
        case .difference: return .difference
        case .exclusion: return .exclusion
        case .hue: return .hue
        case .saturation: return .saturation
        case .color: return .color
        case .luminosity: return .luminosity
        }
    }
    static func of(_ layer: CanvasLayer) -> LayerBlendMode {
        LayerBlendMode(rawValue: layer.blendMode ?? "normal") ?? .normal
    }
}

// MARK: - Gesture controls

private enum GestureAction: String, CaseIterable, Identifiable {
    case undo, redo, clearLayer, eyedropper, toggleEraser, none
    var id: String { rawValue }
    var name: String {
        switch self {
        case .undo: return "Undo"
        case .redo: return "Redo"
        case .clearLayer: return "Clear layer"
        case .eyedropper: return "Eyedropper"
        case .toggleEraser: return "Toggle eraser"
        case .none: return "None"
        }
    }
}

private struct GestureSettings {
    var twoFingerTap: GestureAction = .undo
    var threeFingerTap: GestureAction = .redo
    var longPress: GestureAction = .eyedropper
    var pencilDoubleTap: GestureAction = .toggleEraser
    var pencilSqueeze: GestureAction = .eyedropper

    private static let prefix = "dreambyte.canvas.gesture."
    static func load() -> GestureSettings {
        var settings = GestureSettings()
        let defaults = UserDefaults.standard
        func read(_ key: String, _ fallback: GestureAction) -> GestureAction {
            guard let raw = defaults.string(forKey: prefix + key),
                  let action = GestureAction(rawValue: raw) else { return fallback }
            return action
        }
        settings.twoFingerTap = read("twoFinger", .undo)
        settings.threeFingerTap = read("threeFinger", .redo)
        settings.longPress = read("longPress", .eyedropper)
        settings.pencilDoubleTap = read("pencilDoubleTap", .toggleEraser)
        settings.pencilSqueeze = read("pencilSqueeze", .eyedropper)
        return settings
    }
    func save() {
        let defaults = UserDefaults.standard
        defaults.set(twoFingerTap.rawValue, forKey: Self.prefix + "twoFinger")
        defaults.set(threeFingerTap.rawValue, forKey: Self.prefix + "threeFinger")
        defaults.set(longPress.rawValue, forKey: Self.prefix + "longPress")
        defaults.set(pencilDoubleTap.rawValue, forKey: Self.prefix + "pencilDoubleTap")
        defaults.set(pencilSqueeze.rawValue, forKey: Self.prefix + "pencilSqueeze")
    }
}

private struct GestureControlsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var settings = GestureSettings.load()
    var body: some View {
        NavigationStack {
            Form {
                Section("Touch") {
                    picker("Two-finger tap", selection: $settings.twoFingerTap)
                    picker("Three-finger tap", selection: $settings.threeFingerTap)
                    picker("Long press on canvas", selection: $settings.longPress)
                }
                Section("Apple Pencil") {
                    picker("Double tap", selection: $settings.pencilDoubleTap)
                    picker("Squeeze", selection: $settings.pencilSqueeze)
                }
                Section {
                    Text("Gesture controls apply inside the editor. Long press picks the color under your finger by default, like Procreate's eyedropper.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(DBTheme.navy)
            .navigationTitle("Gesture controls")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: settings.twoFingerTap) { _, _ in settings.save() }
            .onChange(of: settings.threeFingerTap) { _, _ in settings.save() }
            .onChange(of: settings.longPress) { _, _ in settings.save() }
            .onChange(of: settings.pencilDoubleTap) { _, _ in settings.save() }
            .onChange(of: settings.pencilSqueeze) { _, _ in settings.save() }
        }
        .presentationDetents([.medium, .large])
    }
    private func picker(_ title: String, selection: Binding<GestureAction>) -> some View {
        Picker(title, selection: selection) {
            ForEach(GestureAction.allCases) { action in Text(action.name).tag(action) }
        }
    }
}

/// Observes two/three-finger taps at the window level without blocking
/// drawing touches (cancelsTouchesInView = false).
private struct MultiFingerTapObserver: UIViewRepresentable {
    var isActive: Bool
    var onTwoFingerTap: () -> Void
    var onThreeFingerTap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        context.coordinator.isActive = isActive
        context.coordinator.onTwoFingerTap = onTwoFingerTap
        context.coordinator.onThreeFingerTap = onThreeFingerTap
        DispatchQueue.main.async { context.coordinator.install(from: view) }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.install(from: view)
        context.coordinator.isActive = isActive
        context.coordinator.onTwoFingerTap = onTwoFingerTap
        context.coordinator.onThreeFingerTap = onThreeFingerTap
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isActive = false
        var onTwoFingerTap: () -> Void = {}
        var onThreeFingerTap: () -> Void = {}
        private weak var window: UIWindow?
        private var recognizers: [UITapGestureRecognizer] = []

        func install(from view: UIView) {
            guard recognizers.isEmpty, let window = view.window else { return }
            self.window = window
            let two = UITapGestureRecognizer(target: self, action: #selector(handleTwo(_:)))
            two.numberOfTouchesRequired = 2
            two.cancelsTouchesInView = false
            two.delegate = self
            let three = UITapGestureRecognizer(target: self, action: #selector(handleThree(_:)))
            three.numberOfTouchesRequired = 3
            three.cancelsTouchesInView = false
            three.delegate = self
            window.addGestureRecognizer(two)
            window.addGestureRecognizer(three)
            recognizers = [two, three]
        }

        func uninstall() {
            for recognizer in recognizers { window?.removeGestureRecognizer(recognizer) }
            recognizers = []
            window = nil
        }

        @objc private func handleTwo(_ recognizer: UITapGestureRecognizer) {
            if isActive { onTwoFingerTap() }
        }
        @objc private func handleThree(_ recognizer: UITapGestureRecognizer) {
            if isActive { onThreeFingerTap() }
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}


/// Pinch-to-zoom plus two-finger pan for the canvas viewport. Recognizers
/// live on the window (like the multi-finger tap observer) so they never
/// block one-finger drawing; the editor cancels any in-progress stroke when
/// a viewport gesture begins, the way Procreate does.
private struct ViewportGestureObserver: UIViewRepresentable {
    var isActive: Bool
    var onBegan: () -> Void
    /// Cumulative pinch scale, two-finger translation and pinch center in
    /// canvas coordinates since the gesture began.
    var onChanged: (CGFloat, CGSize, CGPoint) -> Void
    var onEnded: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        context.coordinator.update(isActive: isActive, onBegan: onBegan,
                                   onChanged: onChanged, onEnded: onEnded)
        DispatchQueue.main.async { context.coordinator.install(from: view) }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.install(from: view)
        context.coordinator.update(isActive: isActive, onBegan: onBegan,
                                   onChanged: onChanged, onEnded: onEnded)
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        private var isActive = false
        private var onBegan: () -> Void = {}
        private var onChanged: (CGFloat, CGSize, CGPoint) -> Void = { _, _, _ in }
        private var onEnded: () -> Void = {}
        private weak var window: UIWindow?
        private weak var canvasView: UIView?
        private var pinch: UIPinchGestureRecognizer?
        private var pan: UIPanGestureRecognizer?
        private var activeRecognizers = 0

        func update(isActive: Bool, onBegan: @escaping () -> Void,
                    onChanged: @escaping (CGFloat, CGSize, CGPoint) -> Void,
                    onEnded: @escaping () -> Void) {
            self.isActive = isActive
            self.onBegan = onBegan
            self.onChanged = onChanged
            self.onEnded = onEnded
        }

        func install(from view: UIView) {
            canvasView = view
            guard pinch == nil, let window = view.window else { return }
            self.window = window
            let pinchRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(handle(_:)))
            pinchRecognizer.cancelsTouchesInView = false
            pinchRecognizer.delegate = self
            let panRecognizer = UIPanGestureRecognizer(target: self, action: #selector(handle(_:)))
            panRecognizer.minimumNumberOfTouches = 2
            panRecognizer.maximumNumberOfTouches = 2
            panRecognizer.cancelsTouchesInView = false
            panRecognizer.delegate = self
            window.addGestureRecognizer(pinchRecognizer)
            window.addGestureRecognizer(panRecognizer)
            pinch = pinchRecognizer
            pan = panRecognizer
        }

        func uninstall() {
            if let pinch { window?.removeGestureRecognizer(pinch) }
            if let pan { window?.removeGestureRecognizer(pan) }
            pinch = nil
            pan = nil
            window = nil
            canvasView = nil
        }

        @objc private func handle(_ recognizer: UIGestureRecognizer) {
            guard isActive, let canvasView else { return }
            switch recognizer.state {
            case .began:
                // Only start a viewport gesture when the touches land on the canvas.
                let location = recognizer.location(in: canvasView)
                guard canvasView.bounds.insetBy(dx: -40, dy: -40).contains(location) else { return }
                activeRecognizers += 1
                if activeRecognizers == 1 { onBegan() }
                emit()
            case .changed:
                if activeRecognizers > 0 { emit() }
            case .ended, .cancelled, .failed:
                if activeRecognizers > 0 {
                    activeRecognizers -= 1
                    if activeRecognizers == 0 { onEnded() }
                }
            default:
                break
            }
        }

        private func emit() {
            guard let canvasView else { return }
            let scale = pinch?.scale ?? 1
            let panTranslation = pan?.translation(in: canvasView) ?? .zero
            let translation = CGSize(width: panTranslation.x, height: panTranslation.y)
            let center = pinch?.location(in: canvasView)
                ?? CGPoint(x: canvasView.bounds.midX, y: canvasView.bounds.midY)
            onChanged(scale, translation, center)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

// MARK: - Projects and store

private struct CanvasProject: Identifiable {
    let id: UUID
    var name: String
    var width: Int
    var height: Int
    var tint: Color
    var preview: UIImage?
    var updated: Date

    init(id: UUID = UUID(), name: String, width: Int, height: Int, tint: Color = DBTheme.blue, preview: UIImage? = nil, updated: Date = Date()) {
        self.id = id
        self.name = name
        self.width = width
        self.height = height
        self.tint = tint
        self.preview = preview
        self.updated = updated
    }
}

private struct ProjectArchive: Codable { var id:UUID; var name:String; var width:Int; var height:Int; var tint:DBColor; var preview:Data?; var updated:Date }

private enum CanvasStore {
 static let key="dreambyte.canvas.projects.v1", favoritesKey="dreambyte.canvas.favoriteColors.v1", recentColorsKey="dreambyte.canvas.recentColors.v1"
 static func loadProjects()->[CanvasProject]? { guard let d=UserDefaults.standard.data(forKey:key),let a=try? JSONDecoder().decode([ProjectArchive].self,from:d) else{return nil}; return a.map{CanvasProject(id:$0.id,name:$0.name,width:$0.width,height:$0.height,tint:$0.tint.color,preview:$0.preview.flatMap{UIImage(data:$0)},updated:$0.updated)} }
 static func saveProjects(_ p:[CanvasProject]) { let a=p.map{ProjectArchive(id:$0.id,name:$0.name,width:$0.width,height:$0.height,tint:DBColor($0.tint),preview:$0.preview?.pngData(),updated:$0.updated)}; if let d=try? JSONEncoder().encode(a){UserDefaults.standard.set(d,forKey:key)} }
 static func loadDocument(_ id:UUID,width:Int,height:Int)->CanvasDocument {
  (try? CanvasDocumentStore.load(id:id)) ?? CanvasDocument(id:id,name:"Untitled Artwork",width:width,height:height)
 }
 static func duplicateDocument(from source:UUID,to destination:UUID,name:String) {
  do { try CanvasDocumentStore.duplicate(source,newID:destination,newName:name) }
  catch { var doc=CanvasDocument(id:destination,name:name,width:1024,height:1024); try? CanvasDocumentStore.save(&doc) }
 }
 static func deleteDocument(_ id:UUID) { try? CanvasDocumentStore.delete(id:id) }
 static func loadFavorites()->[DBColor] { guard let d=UserDefaults.standard.data(forKey:favoritesKey),let a=try? JSONDecoder().decode([DBColor].self,from:d) else{return []};return a }
 static func saveFavorites(_ a:[DBColor]) { if let d=try? JSONEncoder().encode(a){UserDefaults.standard.set(d,forKey:favoritesKey)} }
 static func loadRecentColors()->[DBColor] { guard let d=UserDefaults.standard.data(forKey:recentColorsKey),let a=try? JSONDecoder().decode([DBColor].self,from:d) else{return []};return a }
 static func saveRecentColors(_ a:[DBColor]) { if let d=try? JSONEncoder().encode(a){UserDefaults.standard.set(d,forKey:recentColorsKey)} }

 // Conversion between document strokes (normalized) and editor strokes (document pixels).
 static func editorStroke(_ item: CanvasDocumentStroke, layerOpacity: Double, width: Int, height: Int) -> Stroke {
  var stroke = Stroke(points: item.points.map { CGPoint(x: $0.x * Double(width), y: $0.y * Double(height)) },
                      color: Color(red: item.red, green: item.green, blue: item.blue).opacity(item.alpha),
                      width: CGFloat(item.width), erased: item.isEraser,
                      opacity: item.opacity * layerOpacity,
                      brush: BrushKind(rawValue: item.brush) ?? .pencil,
                      filled: item.isFilled ?? false)
  stroke.id = item.id
  return stroke
 }
 static func documentStroke(_ stroke: Stroke, width: Int, height: Int) -> CanvasDocumentStroke {
  let c = rgbaComponents(stroke.color)
  return CanvasDocumentStroke(id: stroke.id,
   points: stroke.points.map { CanvasDocumentPoint(x: Double($0.x) / Double(max(width, 1)), y: Double($0.y) / Double(max(height, 1))) },
   red: Double(c.r), green: Double(c.g), blue: Double(c.b), alpha: Double(c.a),
   width: Double(stroke.width), opacity: stroke.opacity,
   brush: stroke.brush.rawValue, isEraser: stroke.erased,
   isFilled: stroke.filled ? true : nil)
 }

 // Layer operations (each loads, mutates and saves the document).
 static func mutateDocument(_ id: UUID, _ change: (inout CanvasDocument) -> Void) {
  var doc = loadDocument(id, width: 1, height: 1)
  change(&doc)
  try? CanvasDocumentStore.save(&doc)
 }
 static func addLayer(_ id:UUID,width:Int,height:Int)->Bool {
  var doc=loadDocument(id,width:width,height:height)
  guard doc.addLayer() else{return false}
  try? CanvasDocumentStore.save(&doc); return true
 }
 static func selectLayer(_ id:UUID,layerID:UUID) {
  mutateDocument(id) { doc in
   guard doc.layers.contains(where:{$0.id == layerID}) else{return}
   doc.selectedLayerID=layerID
  }
 }
 static func removeLayer(_ id:UUID,layerID:UUID) {
  mutateDocument(id) { $0.removeLayer(layerID) }
 }
 static func setLayerVisibility(_ id:UUID,layerID:UUID,visible:Bool) {
  mutateDocument(id) { doc in
   guard let i=doc.layers.firstIndex(where:{$0.id == layerID}) else{return}
   doc.layers[i].isVisible=visible
  }
 }
 static func renameLayer(_ id:UUID,layerID:UUID,name:String) {
  mutateDocument(id) { doc in
   guard let i=doc.layers.firstIndex(where:{$0.id == layerID}),!name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
   doc.layers[i].name=name.trimmingCharacters(in:.whitespacesAndNewlines)
  }
 }
 static func setLayerOpacity(_ id:UUID,layerID:UUID,opacity:Double) {
  mutateDocument(id) { doc in
   guard let i=doc.layers.firstIndex(where:{$0.id == layerID}) else{return}
   doc.layers[i].opacity=min(max(opacity,0),1)
  }
 }
 static func duplicateLayer(_ id:UUID,layerID:UUID) {
  mutateDocument(id) { doc in
   guard doc.layers.count < doc.maximumLayers,
         let i=doc.layers.firstIndex(where:{$0.id == layerID}) else{return}
   var copy=doc.layers[i]
   copy.id=UUID()
   copy.name=copy.name+" copy"
   copy.strokes=copy.strokes.map { var s=$0; s.id=UUID(); return s }
   doc.layers.insert(copy,at:i+1)
   doc.selectedLayerID=copy.id
  }
 }
 static func mergeLayerDown(_ id:UUID,layerID:UUID) {
  mutateDocument(id) { doc in
   guard let i=doc.layers.firstIndex(where:{$0.id == layerID}), i>0 else{return}
   let upper=doc.layers[i]
   if doc.layers[i-1].imagePNG == nil { doc.layers[i-1].imagePNG = upper.imagePNG }
   doc.layers[i-1].strokes.append(contentsOf:upper.strokes)
   doc.layers.remove(at:i)
   doc.selectedLayerID=doc.layers[i-1].id
  }
 }
 static func moveLayer(_ id:UUID,layerID:UUID,offset:Int) {
  mutateDocument(id) { doc in
   guard let i=doc.layers.firstIndex(where:{$0.id == layerID}) else{return}
   let destination=i+offset
   guard doc.layers.indices.contains(destination) else{return}
   doc.moveLayer(from:i,to:destination)
  }
 }
 static func setLayerOrder(_ id:UUID,orderedIDs:[UUID]) {
  mutateDocument(id) { doc in
   let byID = Dictionary(uniqueKeysWithValues: doc.layers.map { ($0.id, $0) })
   let reordered = orderedIDs.compactMap { byID[$0] }
   guard reordered.count == doc.layers.count else { return }
   doc.layers = reordered
  }
 }
 static func setLayerBlendMode(_ id:UUID,layerID:UUID,mode:String?) {
  mutateDocument(id) { doc in
   guard let i=doc.layers.firstIndex(where:{$0.id == layerID}) else{return}
   doc.layers[i].blendMode = (mode == "normal") ? nil : mode
  }
 }
 static func renameDocument(_ id:UUID,name:String) {
  mutateDocument(id) { doc in
   let trimmed = name.trimmingCharacters(in:.whitespacesAndNewlines)
   guard !trimmed.isEmpty else { return }
   doc.name = trimmed
  }
 }
 static func toggleLayerFlag(_ id:UUID,layerID:UUID,flag:String) {
  mutateDocument(id) { doc in
   guard let i=doc.layers.firstIndex(where:{$0.id == layerID}) else{return}
   switch flag {
   case "lock": doc.layers[i].isLocked = !(doc.layers[i].isLocked ?? false)
   case "alpha": doc.layers[i].alphaLock = !(doc.layers[i].alphaLock ?? false)
   case "clip": doc.layers[i].clippingMask = !(doc.layers[i].clippingMask ?? false)
   default: break
   }
  }
 }
}

// MARK: - Document rendering (thumbnails and export)

private enum DocumentRenderer {
    static func backgroundColor(_ document: CanvasDocument) -> Color {
        let rgba = document.backgroundRGBA
        guard rgba.count >= 3 else { return .white }
        return Color(red: rgba[0], green: rgba[1], blue: rgba[2]).opacity(rgba.count > 3 ? rgba[3] : 1)
    }

    /// Renders the whole document. maxSide caps the longest side (thumbnails);
    /// nil renders at full document resolution (export).
    static func render(_ document: CanvasDocument, maxSide: CGFloat?) -> UIImage {
        let docWidth = CGFloat(max(document.width, 1))
        let docHeight = CGFloat(max(document.height, 1))
        var scale: CGFloat = 1
        if let maxSide, max(docWidth, docHeight) > maxSide {
            scale = maxSide / max(docWidth, docHeight)
        }
        let size = CGSize(width: max(docWidth * scale, 1), height: max(docHeight * scale, 1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { rendererContext in
            let cg = rendererContext.cgContext
            cg.scaleBy(x: scale, y: scale)
            let fullRect = CGRect(x: 0, y: 0, width: docWidth, height: docHeight)
            cg.setFillColor(UIColor(backgroundColor(document)).cgColor)
            cg.fill(fullRect)
            var previousLayer: CanvasLayer?
            for layer in document.layers where layer.isVisible {
                let layerImage = renderLayer(layer, document: document, scale: scale, includeOpacity: true)
                cg.saveGState()
                cg.setBlendMode(LayerBlendMode.of(layer).cg)
                if layer.isClippingMask, let below = previousLayer {
                    clipToSilhouette(of: below, document: document, in: cg)
                }
                layerImage.draw(in: fullRect)
                cg.restoreGState()
                previousLayer = layer
            }
        }
    }

    static func renderLayer(_ layer: CanvasLayer, document: CanvasDocument, scale: CGFloat, includeOpacity: Bool) -> UIImage {
        let size = CGSize(width: max(CGFloat(max(document.width, 1)) * scale, 1),
                          height: max(CGFloat(max(document.height, 1)) * scale, 1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { rendererContext in
            let cg = rendererContext.cgContext
            cg.scaleBy(x: scale, y: scale)
            if let data = layer.imagePNG, let image = UIImage(data: data) {
                image.draw(in: CGRect(x: 0, y: 0, width: CGFloat(max(document.width, 1)),
                                      height: CGFloat(max(document.height, 1))),
                           blendMode: .normal, alpha: includeOpacity ? CGFloat(min(max(layer.opacity, 0), 1)) : 1)
            }
            for item in layer.strokes {
                let stroke = CanvasStore.editorStroke(item, layerOpacity: includeOpacity ? layer.opacity : 1,
                                                      width: document.width, height: document.height)
                drawStrokeCG(stroke, in: cg)
            }
        }
    }

    private static func clipToSilhouette(of layer: CanvasLayer, document: CanvasDocument, in cg: CGContext) {
        var clip = Path()
        if layer.imagePNG != nil {
            clip.addRect(CGRect(x: 0, y: 0, width: CGFloat(max(document.width, 1)),
                                height: CGFloat(max(document.height, 1))))
        }
        for item in layer.strokes where !item.isEraser {
            let stroke = CanvasStore.editorStroke(item, layerOpacity: 1,
                                                  width: document.width, height: document.height)
            clip.addPath(stroke.silhouettePath)
        }
        cg.addPath(clip.cgPath)
        cg.clip()
    }

    private static func drawStrokeCG(_ stroke: Stroke, in cg: CGContext) {
        cg.saveGState()
        cg.setBlendMode(stroke.erased ? .clear : .normal)
        let baseOpacity = min(max(stroke.opacity, 0), 1)
        let uiColor = UIColor(stroke.color)
        if stroke.filled {
            cg.setFillColor(uiColor.withAlphaComponent(CGFloat(baseOpacity)).cgColor)
            cg.addPath(stroke.path.cgPath)
            cg.fillPath()
            cg.restoreGState()
            return
        }
        let width = max(stroke.width * stroke.brush.widthMultiplier, 0.5)
        let alpha = CGFloat(baseOpacity * stroke.brush.opacityMultiplier)
        func strokePath(lineWidth: CGFloat, alpha: CGFloat) {
            cg.setStrokeColor(uiColor.withAlphaComponent(alpha).cgColor)
            cg.setLineWidth(lineWidth)
            cg.setLineCap(stroke.brush.lineCap)
            cg.setLineJoin(.round)
            cg.addPath(stroke.path.cgPath)
            cg.strokePath()
        }
        func dots(count: Int, spread: CGFloat, radius: CGFloat, alpha: CGFloat, seedBase: Int) {
            cg.setFillColor(uiColor.withAlphaComponent(alpha).cgColor)
            for (index, point) in stroke.points.enumerated() {
                for dot in 0..<count {
                    let seed = index * seedBase + dot * 131
                    let center = CGPoint(x: point.x + deterministicJitter(seed) * spread,
                                         y: point.y + deterministicJitter(seed + 57) * spread)
                    let rect = CGRect(x: center.x - radius, y: center.y - radius,
                                      width: radius * 2, height: radius * 2)
                    cg.fillEllipse(in: rect)
                }
            }
        }
        switch stroke.brush {
        case .airbrush:
            dots(count: 3, spread: width * 0.9, radius: max(width * 0.16, 0.6), alpha: alpha * 0.16, seedBase: 7)
        case .watercolor:
            strokePath(lineWidth: width * 1.5, alpha: alpha * 0.4)
            strokePath(lineWidth: width, alpha: alpha)
        case .charcoal:
            strokePath(lineWidth: width, alpha: alpha)
            dots(count: 2, spread: width * 0.55, radius: max(width * 0.09, 0.5), alpha: alpha * 0.55, seedBase: 11)
        case .pencil:
            strokePath(lineWidth: width * 1.35, alpha: alpha * 0.45)
            strokePath(lineWidth: width, alpha: alpha)
        case .ink, .marker:
            strokePath(lineWidth: width, alpha: alpha)
        }
        cg.restoreGState()
    }


    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// Applies HSB adjustment and/or Gaussian blur to a rendered layer image.
    /// Blur radius is in pixels of `image`; edges are clamped so the blur
    /// does not fade to transparent at the canvas border.
    static func adjustedLayerImage(_ image: UIImage, hue: Double, saturation: Double,
                                   brightness: Double, blurRadius: CGFloat) -> UIImage {
        guard let cgImage = image.cgImage else { return image }
        var ciImage = CIImage(cgImage: cgImage)
        let extent = ciImage.extent
        if hue != 0, let filter = CIFilter(name: "CIHueAdjust") {
            filter.setValue(ciImage, forKey: kCIInputImageKey)
            filter.setValue(Float(hue * 2 * Double.pi), forKey: kCIInputAngleKey)
            if let output = filter.outputImage { ciImage = output }
        }
        if saturation != 0 || brightness != 0, let filter = CIFilter(name: "CIColorControls") {
            filter.setValue(ciImage, forKey: kCIInputImageKey)
            filter.setValue(Float(max(0, 1 + saturation)), forKey: kCIInputSaturationKey)
            filter.setValue(Float(brightness), forKey: kCIInputBrightnessKey)
            filter.setValue(Float(1), forKey: kCIInputContrastKey)
            if let output = filter.outputImage { ciImage = output }
        }
        if blurRadius > 0.1, let filter = CIFilter(name: "CIGaussianBlur") {
            filter.setValue(ciImage.clampedToExtent(), forKey: kCIInputImageKey)
            filter.setValue(Float(blurRadius), forKey: kCIInputRadiusKey)
            if let output = filter.outputImage { ciImage = output.cropped(to: extent) }
        }
        guard let output = ciContext.createCGImage(ciImage, from: extent) else { return image }
        return UIImage(cgImage: output, scale: image.scale, orientation: image.imageOrientation)
    }

    /// Rotates a full-canvas layer image by 90 degrees.
    static func rotatedImage(_ image: UIImage, clockwise: Bool) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = false
        let newSize = CGSize(width: image.size.height, height: image.size.width)
        let renderer = UIGraphicsImageRenderer(size: newSize, format: format)
        return renderer.image { rendererContext in
            let cg = rendererContext.cgContext
            if clockwise {
                cg.translateBy(x: newSize.width, y: 0)
                cg.rotate(by: .pi / 2)
            } else {
                cg.translateBy(x: 0, y: newSize.height)
                cg.rotate(by: -.pi / 2)
            }
            image.draw(at: .zero)
        }
    }

    /// Renders one animation frame: background plus a single layer (with its
    /// opacity and blend mode), used for frame thumbnails and GIF export.
    static func renderFrame(_ document: CanvasDocument, layer: CanvasLayer, maxSide: CGFloat?) -> UIImage {
        let docWidth = CGFloat(max(document.width, 1))
        let docHeight = CGFloat(max(document.height, 1))
        var scale: CGFloat = 1
        if let maxSide, max(docWidth, docHeight) > maxSide {
            scale = maxSide / max(docWidth, docHeight)
        }
        let size = CGSize(width: max(docWidth * scale, 1), height: max(docHeight * scale, 1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { rendererContext in
            let cg = rendererContext.cgContext
            cg.scaleBy(x: scale, y: scale)
            let fullRect = CGRect(x: 0, y: 0, width: docWidth, height: docHeight)
            cg.setFillColor(UIColor(backgroundColor(document)).cgColor)
            cg.fill(fullRect)
            let layerImage = renderLayer(layer, document: document, scale: scale, includeOpacity: true)
            cg.saveGState()
            cg.setBlendMode(LayerBlendMode.of(layer).cg)
            layerImage.draw(in: fullRect)
            cg.restoreGState()
        }
    }

    /// Animated GIF of every layer as a frame, looping forever. Frames are
    /// capped at 800 px on the longest side to keep the file reasonable.
    static func animatedGIF(_ document: CanvasDocument, fps: Double) -> Data? {
        guard !document.layers.isEmpty else { return nil }
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData, UTType.gif.identifier as CFString, document.layers.count, nil) else { return nil }
        let fileProperties: [String: Any] = [
            kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFLoopCount as String: 0]
        ]
        CGImageDestinationSetProperties(destination, fileProperties as CFDictionary)
        let delay = 1.0 / min(max(fps, 1), 24)
        let frameProperties: [String: Any] = [
            kCGImagePropertyGIFDictionary as String: [kCGImagePropertyGIFDelayTime as String: delay]
        ]
        for layer in document.layers {
            let frame = renderFrame(document, layer: layer, maxSide: 800)
            guard let cgImage = frame.cgImage else { return nil }
            CGImageDestinationAddImage(destination, cgImage, frameProperties as CFDictionary)
        }
        return CGImageDestinationFinalize(destination) ? (mutableData as Data) : nil
    }

    /// Samples one pixel of an image at normalized coordinates (0...1).
    static func samplePixel(_ image: UIImage, normalizedX: CGFloat, normalizedY: CGFloat) -> Color? {
        guard let cgImage = image.cgImage else { return nil }
        let x = min(max(Int(normalizedX * CGFloat(cgImage.width)), 0), cgImage.width - 1)
        let y = min(max(Int(normalizedY * CGFloat(cgImage.height)), 0), cgImage.height - 1)
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8,
                                      bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let cropped = cgImage.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return nil }
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Color(red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
    }
}
private struct Preset: Identifiable {
    let id = UUID()
    let name: String
    let width: Int
    let height: Int
    let detail: String
    static let all: [Preset] = [
        .init(name: "Screen Size", width: 2732, height: 2048, detail: "P3 · Landscape"),
        .init(name: "Square", width: 2048, height: 2048, detail: "sRGB"),
        .init(name: "4K", width: 4096, height: 2160, detail: "sRGB · UHD"),
        .init(name: "A4", width: 2480, height: 3508, detail: "300 DPI"),
        .init(name: "4 × 6 Photo", width: 1200, height: 1800, detail: "300 DPI"),
        .init(name: "Paper", width: 2550, height: 3300, detail: "Letter · 300 DPI"),
        .init(name: "Untitled Canvas", width: 3500, height: 4200, detail: "Custom portrait"),
        .init(name: "Wide Canvas", width: 3760, height: 2000, detail: "Custom landscape")
    ]
}

struct DreamByteRootView: View {
    @Namespace private var canvasZoom
    @State private var projects: [CanvasProject] = []
    @State private var selectedIDs: Set<UUID> = []
    @State private var selectionMode = false
    @State private var activeProject: CanvasProject?
    @State private var showNewCanvas = false
    @State private var showAppearance = false
    @State private var showGestureControls = false
    @State private var showImporter = false
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    @State private var surfaceStyle: SurfaceStyle = .classic
    @State private var exportItem: SharePayload?
    @State private var showPreview: CanvasProject?
    @State private var renameProjectTarget: CanvasProject?
    @State private var renameProjectText = ""

    private var glass: Bool { surfaceStyle != .classic }

    var body: some View {
        Group {
            if let project = activeProject {
                DrawingEditorView(project: project, surfaceStyle: surfaceStyle, zoomNamespace: canvasZoom,
                                  onBack: { withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { activeProject = nil } },
                                  onExport: { exportItem = $0 },
                                  onThumbnail: { id, image in updateThumbnail(id: id, image: image) },
                                  onRename: { id, name in renameProject(id: id, name: name) },
                                  onCanvasSizeChanged: { id, width, height in updateProjectSize(id: id, width: width, height: height) })
                .transition(.opacity)
            } else {
                gallery
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .background(DBTheme.navy.ignoresSafeArea())
        .tint(DBTheme.blue)
        .onAppear {
            if let restored=CanvasStore.loadProjects(){projects=restored}else{CanvasStore.saveProjects(projects)}
            if let saved = UserDefaults.standard.string(forKey: "dreambyte.canvas.surface"),
               let style = SurfaceStyle(rawValue: saved) { surfaceStyle = style.compatibleValue }
            fillMissingThumbnails()
        }
        .onChange(of: surfaceStyle) { _, newValue in
            let compatible = newValue.compatibleValue
            if compatible != newValue { surfaceStyle = compatible }
            UserDefaults.standard.set(compatible.rawValue, forKey: "dreambyte.canvas.surface")
        }
        .sheet(isPresented: $showNewCanvas) {
            NewCanvasSheet { preset in
                let project = CanvasProject(name: "Untitled Artwork", width: preset.width, height: preset.height)
                var document = CanvasDocument(id: project.id, name: project.name, width: project.width, height: project.height)
                try? CanvasDocumentStore.save(&document)
                var newProject = project
                newProject.preview = DocumentRenderer.render(document, maxSide: 600)
                projects.insert(newProject, at: 0)
                CanvasStore.saveProjects(projects)
                withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { activeProject = newProject }
                selectedIDs.removeAll()
                selectionMode = false
            }
        }
        .sheet(isPresented: $showAppearance) {
            AppearanceSheet(style: $surfaceStyle)
        }
        .sheet(isPresented: $showGestureControls) {
            GestureControlsSheet()
        }
        .sheet(item: $showPreview) { project in
            ProjectPreviewSheet(project: project) { withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { activeProject = project } }
        }
        .sheet(item: $exportItem) { item in
            ShareSheet(items: item.items)
                .presentationDetents([.medium, .large])
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.data, .image],
                      allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls { importFile(url) }
            CanvasStore.saveProjects(projects)
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, newItem in
            guard let newItem else { return }
            Task { @MainActor in
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    addPhotoProject(image: image, name: "Imported Photo")
                }
                photoItem = nil
            }
        }
        .alert("Rename project", isPresented: Binding(get: { renameProjectTarget != nil },
                                                      set: { if !$0 { renameProjectTarget = nil } })) {
            TextField("Project name", text: $renameProjectText)
            Button("Cancel", role: .cancel) { renameProjectTarget = nil }
            Button("Save") {
                if let target = renameProjectTarget {
                    renameProject(id: target.id, name: renameProjectText)
                }
                renameProjectTarget = nil
            }
        }
    }

    private func renameProject(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let index = projects.firstIndex(where: { $0.id == id }) {
            projects[index].name = trimmed
            projects[index].updated = Date()
            CanvasStore.saveProjects(projects)
        }
        if activeProject?.id == id { activeProject?.name = trimmed }
        CanvasStore.renameDocument(id, name: trimmed)
    }

    /// Keeps the gallery tile size in sync after rotating the canvas.
    private func updateProjectSize(id: UUID, width: Int, height: Int) {
        var changed = false
        if let index = projects.firstIndex(where: { $0.id == id }),
           projects[index].width != width || projects[index].height != height {
            projects[index].width = width
            projects[index].height = height
            projects[index].updated = Date()
            changed = true
        }
        if activeProject?.id == id {
            activeProject?.width = width
            activeProject?.height = height
        }
        if changed { CanvasStore.saveProjects(projects) }
    }

    private func updateThumbnail(id: UUID, image: UIImage) {
        guard let index = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[index].preview = image
        projects[index].updated = Date()
        CanvasStore.saveProjects(projects)
    }

    /// Older projects may have no rendered cover yet; render one from the
    /// document instead of showing the colored placeholder.
    private func fillMissingThumbnails() {
        var changed = false
        for index in projects.indices where projects[index].preview == nil {
            let project = projects[index]
            let document = CanvasStore.loadDocument(project.id, width: project.width, height: project.height)
            projects[index].preview = DocumentRenderer.render(document, maxSide: 600)
            changed = true
        }
        if changed { CanvasStore.saveProjects(projects) }
    }

    private func importFile(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        if url.pathExtension.lowercased() == "cnvs",
           let imported = try? CanvasDocumentStore.decode(data) {
            var document = imported
            document.id = UUID()
            if document.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                document.name = url.deletingPathExtension().lastPathComponent
            }
            if document.layers.isEmpty {
                let layer = CanvasLayer(name: "Layer 1")
                document.layers = [layer]
                document.selectedLayerID = layer.id
            }
            try? CanvasDocumentStore.save(&document)
            let project = CanvasProject(id: document.id, name: document.name, width: document.width, height: document.height,
                                        tint: DBTheme.blue,
                                        preview: DocumentRenderer.render(document, maxSide: 600))
            projects.insert(project, at: 0)
        } else if let image = UIImage(data: data) {
            addPhotoProject(image: image, name: url.deletingPathExtension().lastPathComponent)
        }
    }

    private func addPhotoProject(image: UIImage, name: String) {
        let size = image.size
        var project = CanvasProject(name: name, width: max(Int(size.width), 1), height: max(Int(size.height), 1),
                                    tint: DBTheme.blue, preview: image)
        var document = CanvasDocument(id: project.id, name: project.name, width: project.width, height: project.height, importedImagePNG: image.pngData())
        try? CanvasDocumentStore.save(&document)
        project.preview = DocumentRenderer.render(document, maxSide: 600)
        projects.insert(project, at: 0)
        CanvasStore.saveProjects(projects)
    }

    private var gallery: some View {
        VStack(spacing: 0) {
            galleryHeader
            if selectionMode { selectionToolbar.transition(.move(edge: .top).combined(with: .opacity)) }
            if projects.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    Image(systemName: "paintbrush.pointed")
                        .font(.system(size: 52, weight: .ultraLight))
                        .foregroundStyle(DBTheme.ice.opacity(0.8))
                    Text("Your gallery is empty").font(.title3.weight(.semibold))
                    Text("Create your first canvas. Your art, your rules —\nno subscription, no rent for drawing.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button { showNewCanvas = true } label: {
                        Label("New Canvas", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 32)
            } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 22)], alignment: .leading, spacing: 26) {
                    ForEach(projects) { project in
                        ProjectTile(project: project, selected: selectedIDs.contains(project.id), selectionMode: selectionMode, zoomNamespace: canvasZoom,
                                    onTap: { tileTapped(project) },
                                    onLongPress: { withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { selectionMode = true; selectedIDs.insert(project.id) } })
                    }
                }
                .padding(.horizontal, 26)
                .padding(.top, 24)
                .padding(.bottom, 42)
            }
            }
        }
        .background(DBTheme.navy.ignoresSafeArea())
    }

    private var galleryHeader: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("DreamByte Canvas").font(.system(size: 27, weight: .bold, design: .rounded))
                Text("CREATIVE STUDIO").font(.system(size: 9, weight: .bold, design: .rounded)).tracking(2.4).foregroundStyle(DBTheme.ice.opacity(0.75))
            }
            Spacer()
            if selectionMode {
                Button("Cancel") { selectionMode = false; selectedIDs.removeAll() }
                    .buttonStyle(.bordered)
            } else {
                Button { showGestureControls = true } label: { Image(systemName: "hand.tap").font(.title3) }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Gesture controls")
                Button { showAppearance = true } label: { Image(systemName: "slider.horizontal.3").font(.title3) }
                    .buttonStyle(.bordered)
                Menu {
                    Button { selectionMode = true } label: { Label("Select", systemImage: "checkmark.circle") }
                    Button { showImporter = true } label: { Label("Import .cnvs or image", systemImage: "square.and.arrow.down") }
                    Button { showPhotoPicker = true } label: { Label("Photo from Library", systemImage: "photo.on.rectangle") }
                    Button { showImporter = true } label: { Label("Photo from Files", systemImage: "folder") }
                    Button { showNewCanvas = true } label: { Label("New Canvas", systemImage: "plus") }
                } label: {
                    Image(systemName: "plus").font(.title3.weight(.semibold))
                        .frame(width: 42, height: 42)
                        .background(DBTheme.blue, in: RoundedRectangle(cornerRadius: 13))
                }
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 18)
        .background(DBSurface(style: surfaceStyle, cornerRadius: 0))
        .overlay(alignment: .bottom) { Rectangle().fill(DBTheme.blue.opacity(0.75)).frame(height: 1.5) }
    }

    private var selectionToolbar: some View {
        HStack(spacing: 0) {
            selectionAction("Stack", symbol: "square.stack.3d.up") { }
            selectionAction("Preview", symbol: "eye") { if let item = projects.first(where: { selectedIDs.contains($0.id) }) { showPreview = item } }
            selectionAction("Rename", symbol: "pencil") {
                if let item = projects.first(where: { selectedIDs.contains($0.id) }) {
                    renameProjectTarget = item
                    renameProjectText = item.name
                }
            }
            selectionAction("Share", symbol: "square.and.arrow.up") { shareSelected() }
            selectionAction("Duplicate", symbol: "plus.square.on.square") { duplicateSelected() }
            selectionAction("Delete", symbol: "trash", tint: .red) { deleteSelected() }
        }
        .padding(.vertical, 10)
        .background(DBSurface(style: surfaceStyle, cornerRadius: 0))
    }

    private func selectionAction(_ title: String, symbol: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                Text(title).font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(tint.opacity(selectedIDs.isEmpty ? 0.35 : 0.9))
            .frame(maxWidth: .infinity)
        }
        .disabled(selectedIDs.isEmpty)
    }

    private func tileTapped(_ project: CanvasProject) {
        if selectionMode {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                if selectedIDs.contains(project.id) { selectedIDs.remove(project.id) } else { selectedIDs.insert(project.id) }
                if selectedIDs.isEmpty { selectionMode = false }
            }
        } else {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { activeProject = project }
        }
    }

    private func duplicateSelected() {
        let originals = projects.filter { selectedIDs.contains($0.id) }
        let copies = originals.map { original -> CanvasProject in
            let copy = CanvasProject(name: original.name + " Copy", width: original.width, height: original.height, tint: original.tint, preview: original.preview)
            CanvasStore.duplicateDocument(from: original.id, to: copy.id, name: copy.name)
            return copy
        }
        projects.insert(contentsOf: copies, at: 0)
        CanvasStore.saveProjects(projects)
        selectedIDs.removeAll()
        selectionMode = false
    }

    private func deleteSelected() {
        for project in projects where selectedIDs.contains(project.id) { CanvasStore.deleteDocument(project.id) }
        projects.removeAll { selectedIDs.contains($0.id) }
        CanvasStore.saveProjects(projects)
        selectedIDs.removeAll()
        selectionMode = false
    }

    /// Shares the selected project as a .cnvs document file.
    private func shareSelected() {
        guard let project = projects.first(where: { selectedIDs.contains($0.id) }) else { return }
        let document = CanvasStore.loadDocument(project.id, width: project.width, height: project.height)
        if let payload = SharePayload.cnvs(document: document, name: project.name) {
            exportItem = payload
        }
    }
}
private struct ProjectTile: View {
    let project: CanvasProject
    let selected: Bool
    let selectionMode: Bool
    let zoomNamespace: Namespace.ID
    let onTap: () -> Void
    let onLongPress: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .topTrailing) {
                artwork
                    .matchedGeometryEffect(id: project.id, in: zoomNamespace)
                    .aspectRatio(CGFloat(project.width) / CGFloat(max(project.height, 1)), contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(selected ? DBTheme.blue : .white.opacity(0.10), lineWidth: selected ? 3 : 1))
                if selected {
                    Image(systemName: "checkmark.circle.fill").font(.title2).symbolRenderingMode(.palette).foregroundStyle(.white, DBTheme.blue).padding(7).transition(.scale.combined(with: .opacity))
                }
            }
            HStack(spacing: 7) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? DBTheme.blue : .white.opacity(0.65))
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text("\(project.width) × \(project.height) px").font(.system(size: 9)).foregroundStyle(.white.opacity(0.48))
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .onLongPressGesture(minimumDuration: 0.45, perform: onLongPress)
    }

    @ViewBuilder private var artwork: some View {
        if let image = project.preview {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            ZStack {
                LinearGradient(colors: [project.tint.opacity(0.92), project.tint.opacity(0.42), Color.black.opacity(0.85)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().fill(.white.opacity(0.13)).frame(width: 100, height: 100).blur(radius: 18).offset(x: 28, y: -30)
                Image(systemName: "scribble.variable").font(.system(size: 35, weight: .ultraLight)).foregroundStyle(.white.opacity(0.75))
            }
        }
    }
}

private struct NewCanvasSheet: View {
    let onCreate: (Preset) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        CustomCanvasView { preset in
                            onCreate(preset)
                            dismiss()
                        }
                    } label: {
                        HStack(spacing: 14) {
                            RoundedRectangle(cornerRadius: 5).fill(DBTheme.blue)
                                .frame(width: 42, height: 52)
                                .overlay(Image(systemName: "slider.horizontal.3").foregroundStyle(.white))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Custom Canvas").font(.body.weight(.semibold))
                                Text("Width, height, DPI and units").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }.foregroundStyle(.primary)
                }
                Section {
                    ForEach(Preset.all) { preset in
                        Button {
                            onCreate(preset)
                            dismiss()
                        } label: {
                            HStack(spacing: 14) {
                                RoundedRectangle(cornerRadius: 5).fill(DBTheme.blue.opacity(0.18))
                                    .frame(width: 42, height: 52)
                                    .overlay(Image(systemName: "rectangle.portrait").foregroundStyle(DBTheme.ice))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(preset.name).font(.body.weight(.semibold))
                                    Text("\(preset.width) × \(preset.height) px · \(preset.detail)").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                        }.foregroundStyle(.primary)
                    }
                } header: { Text("New canvas") }
            }
            .scrollContentBackground(.hidden)
            .background(DBTheme.navy)
            .navigationTitle("Canvas presets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct CustomCanvasView: View {
    let onCreate: (Preset) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = "Untitled Canvas"
    @State private var widthText = "2750"
    @State private var heightText = "3500"
    @State private var dpiText = "300"
    @State private var unit = "Pixels"
    private let units = ["Pixels", "Inches", "Centimeters", "Millimeters"]

    private var dpi: Double { min(max(Double(dpiText) ?? 300, 72), 1200) }
    private func pixels(_ text: String) -> Int {
        let value = Double(text) ?? 0
        let px: Double
        switch unit {
        case "Inches": px = value * dpi
        case "Centimeters": px = value / 2.54 * dpi
        case "Millimeters": px = value / 25.4 * dpi
        default: px = value
        }
        return min(max(Int(px.rounded()), 1), 16384)
    }
    private var widthPx: Int { pixels(widthText) }
    private var heightPx: Int { pixels(heightText) }
    private var maximumLayers: Int {
        let megapixels = Double(widthPx * heightPx) / 1_000_000
        return min(max(Int(500 / max(megapixels, 1)), 4), 500)
    }
    private var isValid: Bool { (Double(widthText) ?? 0) > 0 && (Double(heightText) ?? 0) > 0 }

    var body: some View {
        Form {
            Section("Dimensions") {
                TextField("Name", text: $name)
                HStack {
                    Text("Width")
                    Spacer()
                    TextField("Width", text: $widthText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 110)
                    Text(unit == "Pixels" ? "px" : unit == "Inches" ? "in" : unit == "Centimeters" ? "cm" : "mm")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("Height")
                    Spacer()
                    TextField("Height", text: $heightText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 110)
                    Text(unit == "Pixels" ? "px" : unit == "Inches" ? "in" : unit == "Centimeters" ? "cm" : "mm")
                        .foregroundStyle(.secondary)
                }
                Picker("Units", selection: $unit) {
                    ForEach(units, id: \.self) { Text($0).tag($0) }
                }
            }
            Section("Canvas properties") {
                HStack {
                    Text("DPI")
                    Spacer()
                    TextField("DPI", text: $dpiText)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 110)
                }
                LabeledContent("Size", value: "\(widthPx) × \(heightPx) px")
                LabeledContent("Maximum Layers", value: "\(maximumLayers)")
            }
            Section {
                Text("Your canvas, your rules. DreamByte Canvas does not claim rights over your artwork.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(DBTheme.navy)
        .navigationTitle("Custom Canvas")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Create") {
                    let preset = Preset(name: name.isEmpty ? "Untitled Canvas" : name,
                                        width: widthPx, height: heightPx,
                                        detail: "\(Int(dpi)) DPI · Custom")
                    onCreate(preset)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!isValid)
            }
        }
    }
}

private struct AppearanceSheet: View {
    @Binding var style: SurfaceStyle
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("Interface material") {
                    Picker("Appearance", selection: $style) {
                        ForEach(SurfaceStyle.available) { item in Text(item.rawValue).tag(item) }
                    }.pickerStyle(.inline)
                    Text(style == .classic ? "Solid, opaque panels." : style == .hybrid ? "A mix of solid and translucent surfaces." : "Translucent system materials with a glass-inspired DreamByte finish.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("DreamByte Canvas") {
                    LabeledContent("Studio", value: "DreamByte Studios")
                    LabeledContent("Minimum OS", value: "iOS/iPadOS 18")
                    LabeledContent("Liquid Glass", value: "iOS/iPadOS 26+")
                }
            }
            .navigationTitle("Appearance")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ProjectPreviewSheet: View {
    let project: CanvasProject
    let open: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rendered: UIImage?
    var body: some View {
        VStack(spacing: 16) {
            Text(project.name).font(.title2.bold())
            if let image = rendered ?? project.preview {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 360)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                RoundedRectangle(cornerRadius: 16).fill(Color.white).frame(height: 300)
            }
            Text("\(project.width) × \(project.height) px").foregroundStyle(.secondary)
            Button("Open artwork") { dismiss(); open() }.buttonStyle(.borderedProminent)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DBTheme.navy)
        .presentationDetents([.medium, .large])
        .onAppear {
            let document = CanvasStore.loadDocument(project.id, width: project.width, height: project.height)
            rendered = DocumentRenderer.render(document, maxSide: 900)
        }
    }
}

// MARK: - Brush library

private struct BrushLibrarySheet: View {
    @Binding var brush: BrushKind
    let title: String
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                ForEach(BrushKind.allCases) { kind in
                    Button {
                        brush = kind
                        dismiss()
                    } label: {
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(kind.name).font(.body.weight(.semibold))
                                Text(kind.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(width: 130, alignment: .leading)
                            BrushPreview(kind: kind)
                                .frame(height: 44)
                                .frame(maxWidth: .infinity)
                            if brush == kind {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(DBTheme.blue)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(DBTheme.navy)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct BrushPreview: View {
    let kind: BrushKind
    var body: some View {
        Canvas { context, size in
            var points: [CGPoint] = []
            let steps = 40
            for step in 0...steps {
                let t = CGFloat(step) / CGFloat(steps)
                let x = 8 + t * max(size.width - 16, 1)
                let y = size.height / 2 + sin(t * .pi * 2) * size.height * 0.22
                points.append(CGPoint(x: x, y: y))
            }
            let stroke = Stroke(points: points, color: DBTheme.ice, width: 9, opacity: 1, brush: kind)
            drawStroke(stroke, in: context)
        }
    }
}

// MARK: - Editor

private enum SelectionKind { case rectangle, freehand }

/// One undo/redo step. Normal edits remember which layer they touched, so
/// history survives opening the layers sheet and switching layers. Canvas
/// flip stores a full document snapshot instead.
private struct UndoEntry {
    var layerID: UUID
    var strokes: [Stroke]
    var documentSnapshot: CanvasDocument?
}

/// Captured at the start of a transform handle drag.
private struct TransformDragStart {
    var offset: CGSize
    var scaleX: CGFloat
    var scaleY: CGFloat
    var rotation: Double
    var startPoint: CGPoint
}

private struct DrawingEditorView: View {
    let project: CanvasProject
    let surfaceStyle: SurfaceStyle
    let zoomNamespace: Namespace.ID
    let onBack: () -> Void
    let onExport: (SharePayload) -> Void
    let onThumbnail: (UUID, UIImage) -> Void
    let onRename: (UUID, String) -> Void
    let onCanvasSizeChanged: (UUID, Int, Int) -> Void

    @State private var document: CanvasDocument?
    @State private var strokes: [Stroke] = []
    @State private var activeStroke: Stroke?
    @State private var layerImages: [UUID: UIImage] = [:]
    @State private var undoStack: [UndoEntry] = []
    @State private var redoStack: [UndoEntry] = []
    @State private var projectName: String = ""
    @State private var showRenameProject = false
    @State private var renameProjectText = ""
    @State private var tool: DrawingTool = .brush
    @State private var previousTool: DrawingTool = .brush
    @State private var brush: BrushKind = .pencil
    @State private var color: Color = DBTheme.blue
    @State private var brushSize: Double = 8
    @State private var opacity: Double = 100
    @State private var symmetryOn = false
    @State private var gestureSettings = GestureSettings.load()
    @State private var favoriteColors = [DBColor]()
    @State private var showLayers = false
    @State private var showColorPicker = false
    @State private var showBrushLibrary = false
    @State private var brushLibraryForEraser = false
    @State private var showActions = false
    @State private var showAdjustments = false
    @State private var showSelectionMenu = false
    @State private var showCanvasInfo = false
    @State private var showGestureControls = false
    @State private var showExport = false
    @State private var showInsertPhoto = false
    @State private var insertPhotoItem: PhotosPickerItem?
    @State private var showAddText = false
    @State private var addTextValue = ""
    @State private var selectionKind: SelectionKind?
    @State private var selectionPoints: [CGPoint] = []
    @State private var selectedStrokeIDs: Set<UUID> = []
    @State private var lastDocumentPoint: CGPoint?
    @State private var strokeStartTime: Date?
    @State private var anchorPoint: CGPoint?
    @State private var lastSignificantMoveTime: Date?
    @State private var canvasFrame: CGRect = .zero
    @State private var colorDragOffset: CGSize = .zero
    @State private var lastThumbnailTime = Date.distantPast
    @State private var adjHue: Double = 0
    @State private var adjSaturation: Double = 0
    @State private var adjBrightness: Double = 0
    @State private var adjLayerOpacity: Double = 1
    @State private var adjBlur: Double = 0
    @State private var adjustmentBaseImage: UIImage?
    @State private var adjustmentPreviewImage: UIImage?
    @State private var viewportScale: CGFloat = 1
    @State private var viewportOffset: CGSize = .zero
    @State private var viewportGestureStartScale: CGFloat = 1
    @State private var viewportGestureStartOffset: CGSize = .zero
    @State private var viewportGestureAnchor: CGPoint?
    @State private var viewportGestureActive = false
    @State private var suppressDrawingUntil = Date.distantPast
    @State private var activeStrokeUndoPushed = false
    @State private var recentColors: [DBColor] = []
    @State private var streamlineOn = UserDefaults.standard.object(forKey: "dreambyte.canvas.streamline") as? Bool ?? true
    // Visual transform of the selected layer (handles over the canvas).
    @State private var transformActive = false
    @State private var transformCenter: CGPoint = .zero
    @State private var transformBounds: CGRect = .zero
    @State private var transformOffset: CGSize = .zero
    @State private var transformScaleX: CGFloat = 1
    @State private var transformScaleY: CGFloat = 1
    @State private var transformRotation: Double = 0
    @State private var transformDragStart: TransformDragStart?
    // Animation mode: each layer is a frame.
    @State private var animationEnabled = false
    @State private var animationFPS: Double = 12
    @State private var onionSkinOn = true
    @State private var onionSkinOpacity: Double = 0.35
    @State private var isPlaying = false
    @State private var frameThumbnails: [UUID: UIImage] = [:]

    private var glass: Bool { surfaceStyle != .classic }
    private var selectedLayer: CanvasLayer? {
        guard let document else { return nil }
        return document.layers.first(where: { $0.id == document.selectedLayerID }) ?? document.layers.first
    }
    private var isLayerLocked: Bool { selectedLayer?.locked ?? false }
    private var backgroundColor: Color {
        document.map { DocumentRenderer.backgroundColor($0) } ?? .white
    }
    /// Document dimensions are the source of truth (rotating swaps them).
    private var canvasWidth: Int { max(document?.width ?? project.width, 1) }
    private var canvasHeight: Int { max(document?.height ?? project.height, 1) }
    private var isViewportTransformed: Bool {
        abs(viewportScale - 1) > 0.001 || viewportOffset != .zero
    }

    var body: some View {
        VStack(spacing: 0) {
            editorTopBar
                .transition(.move(edge: .top).combined(with: .opacity))
            HStack(spacing: 10) {
                leftControls
                    .transition(.move(edge: .leading).combined(with: .opacity))
                drawingSurface
                    .matchedGeometryEffect(id: project.id, in: zoomNamespace)
                rightTools
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            .padding(10)
            if animationEnabled {
                animationBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .coordinateSpace(name: "editor")
        .background(DBTheme.navy.ignoresSafeArea())
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear { loadEditor() }
        .task(id: isPlaying ? animationFPS : 0) {
            guard isPlaying else { return }
            while !Task.isCancelled {
                let delay = UInt64(1_000_000_000 / min(max(animationFPS, 1), 24))
                try? await Task.sleep(nanoseconds: delay)
                if Task.isCancelled || !isPlaying { break }
                advanceFrame()
            }
        }
        .onDisappear { saveAll(forceThumbnail: true) }
        .onChange(of: strokes.count) { _, _ in saveAll(forceThumbnail: false) }
        .sheet(isPresented: $showLayers, onDismiss: { reloadFromDisk() }) {
            LayersSheet(projectID: project.id, width: canvasWidth, height: canvasHeight,
                        onSelect: { layerID in
                            saveAll(forceThumbnail: false)
                            CanvasStore.selectLayer(project.id, layerID: layerID)
                            reloadFromDisk()
                        },
                        onAdd: { _ = CanvasStore.addLayer(project.id, width: canvasWidth, height: canvasHeight) })
        }
        .sheet(isPresented: $showBrushLibrary) {
            BrushLibrarySheet(brush: $brush, title: brushLibraryForEraser ? "Eraser brushes" : "Brush Library")
        }
        .sheet(isPresented: $showColorPicker) { colorPickerSheet }
        .sheet(isPresented: $showActions) { actionsSheet }
        .sheet(isPresented: $showAdjustments, onDismiss: { clearAdjustmentPreview() }) { adjustmentsSheet }
        .sheet(isPresented: $showGestureControls, onDismiss: { gestureSettings = GestureSettings.load() }) {
            GestureControlsSheet()
        }
        .photosPicker(isPresented: $showInsertPhoto, selection: $insertPhotoItem, matching: .images)
        .onChange(of: insertPhotoItem) { _, newItem in
            guard let newItem else { return }
            Task { @MainActor in
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let image = UIImage(data: data) {
                    insertPhoto(image)
                }
                insertPhotoItem = nil
            }
        }
        .alert("Rename project", isPresented: $showRenameProject) {
            TextField("Project name", text: $renameProjectText)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let trimmed = renameProjectText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    projectName = trimmed
                    if var doc = document {
                        doc.name = trimmed
                        document = doc
                    }
                    saveAll(forceThumbnail: false)
                    onRename(project.id, trimmed)
                }
            }
        }
        .alert("Add text", isPresented: $showAddText) {
            TextField("Text", text: $addTextValue)
            Button("Cancel", role: .cancel) { addTextValue = "" }
            Button("Add") { addText(addTextValue); addTextValue = "" }
        } message: {
            Text("The text is rendered centered on the canvas.")
        }
        .alert("Canvas information", isPresented: $showCanvasInfo) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(canvasInfoText)
        }
        .confirmationDialog("Selection tools", isPresented: $showSelectionMenu, titleVisibility: .visible) {
            Button("Rectangle selection") { startSelection(.rectangle) }
            Button("Freehand selection") { startSelection(.freehand) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Draw around strokes on the current layer, then drag to move them.")
        }
        .confirmationDialog("Export artwork", isPresented: $showExport, titleVisibility: .visible) {
            Button("PNG") { exportImage(format: "png") }
            Button("JPEG") { exportImage(format: "jpg") }
            Button("TIFF") { exportImage(format: "tiff") }
            Button("PDF") { exportImage(format: "pdf") }
            Button("DreamByte Canvas (.cnvs)") { exportCNVS() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Choose an export format.") }
    }

    private var canvasInfoText: String {
        guard let document else { return project.name }
        let strokeCount = document.layers.reduce(0) { $0 + $1.strokes.count }
        return "\(document.name)\n\(document.width) × \(document.height) px\n\(document.layers.count) layers · \(strokeCount) strokes"
    }

    // MARK: Loading and saving

    private func loadEditor() {
        let doc = CanvasStore.loadDocument(project.id, width: canvasWidth, height: canvasHeight)
        document = doc
        projectName = doc.name
        refreshLayerImages(doc)
        strokes = editorStrokes(for: doc)
        favoriteColors = CanvasStore.loadFavorites()
        recentColors = CanvasStore.loadRecentColors()
        gestureSettings = GestureSettings.load()
        loadAnimationState(from: doc)
        refreshFrameThumbnails(doc)
        onCanvasSizeChanged(project.id, doc.width, doc.height)
    }

    private func loadAnimationState(from doc: CanvasDocument) {
        animationEnabled = doc.animationEnabled ?? false
        animationFPS = min(max(doc.animationFPS ?? 12, 1), 24)
        onionSkinOn = doc.onionSkinEnabled ?? true
        onionSkinOpacity = min(max(doc.onionSkinOpacity ?? 0.35, 0.05), 0.9)
        if !animationEnabled { isPlaying = false }
    }

    /// Writes animation settings into the document and saves.
    private func persistAnimationState() {
        guard var doc = document else { return }
        doc.animationEnabled = animationEnabled
        doc.animationFPS = animationFPS
        doc.onionSkinEnabled = onionSkinOn
        doc.onionSkinOpacity = onionSkinOpacity
        document = doc
        saveAll(forceThumbnail: false)
    }

    private func refreshFrameThumbnails(_ doc: CanvasDocument) {
        guard animationEnabled else { frameThumbnails = [:]; return }
        var thumbs = frameThumbnails
        let liveIDs = Set(doc.layers.map(\.id))
        thumbs = thumbs.filter { liveIDs.contains($0.key) }
        for layer in doc.layers where layer.id == doc.selectedLayerID || thumbs[layer.id] == nil {
            thumbs[layer.id] = DocumentRenderer.renderFrame(doc, layer: layer, maxSide: 160)
        }
        frameThumbnails = thumbs
    }

    private func editorStrokes(for doc: CanvasDocument) -> [Stroke] {
        guard let layer = doc.layers.first(where: { $0.id == doc.selectedLayerID }) ?? doc.layers.first else { return [] }
        return layer.strokes.map {
            CanvasStore.editorStroke($0, layerOpacity: 1, width: doc.width, height: doc.height)
        }
    }

    private func reloadFromDisk() {
        let doc = CanvasStore.loadDocument(project.id, width: canvasWidth, height: canvasHeight)
        document = doc
        refreshLayerImages(doc)
        strokes = editorStrokes(for: doc)
        loadAnimationState(from: doc)
        refreshFrameThumbnails(doc)
    }

    private func refreshLayerImages(_ doc: CanvasDocument) {
        var images: [UUID: UIImage] = [:]
        for layer in doc.layers {
            if let data = layer.imagePNG, let image = UIImage(data: data) {
                images[layer.id] = image
            }
        }
        layerImages = images
    }

    private var hasAnyLayerImage: Bool {
        document?.layers.contains(where: { $0.imagePNG != nil }) ?? false
    }

    /// Writes the live strokes into the document, saves it, and refreshes the
    /// gallery cover (throttled unless forced).
    /// Writes the live strokes into the in-memory document (no disk write).
    private func syncDocument() {
        guard var doc = document else { return }
        if doc.layers.isEmpty {
            let layer = CanvasLayer(name: "Layer 1")
            doc.layers = [layer]
            doc.selectedLayerID = layer.id
        }
        let index = doc.layers.firstIndex(where: { $0.id == doc.selectedLayerID }) ?? 0
        doc.layers[index].strokes = strokes.map {
            CanvasStore.documentStroke($0, width: doc.width, height: doc.height)
        }
        document = doc
    }

    private func saveAll(forceThumbnail: Bool) {
        syncDocument()
        guard var doc = document else { return }
        try? CanvasDocumentStore.save(&doc)
        if animationEnabled { refreshFrameThumbnails(doc) }
        if forceThumbnail || Date().timeIntervalSince(lastThumbnailTime) > 1.5 {
            lastThumbnailTime = Date()
            onThumbnail(project.id, DocumentRenderer.render(doc, maxSide: 600))
        }
    }

    // MARK: Top bar and side controls

    private var editorTopBar: some View {
        HStack(spacing: 0) {
            Button(action: onBack) { Label("Gallery", systemImage: "chevron.left").font(.subheadline.weight(.semibold)) }
                .frame(minWidth: 88, alignment: .leading)
            editorIcon("wrench.and.screwdriver", title: "Actions") { showActions = true }
            editorIcon("wand.and.stars", title: "Adjustments") {
                adjHue = 0; adjSaturation = 0; adjBrightness = 0; adjBlur = 0
                adjLayerOpacity = selectedLayer?.opacity ?? 1
                prepareAdjustmentPreview()
                showAdjustments = true
            }
            editorIcon("scribble.variable", title: "Selection") { showSelectionMenu = true }
            editorIcon("arrow.up.left.and.arrow.down.right", title: "Transform") {
                beginVisualTransform()
            }
            Spacer(minLength: 10)
            Button {
                renameProjectText = projectName
                showRenameProject = true
            } label: {
                Text(projectName.isEmpty ? project.name : projectName)
                    .font(.subheadline.weight(.medium)).lineLimit(1)
                    .foregroundStyle(.white.opacity(0.72))
            }
            .accessibilityLabel("Rename project")
            if isLayerLocked {
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(DBTheme.ice).padding(.leading, 6)
            }
            Spacer(minLength: 10)
            Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(undoStack.isEmpty)
            Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }.disabled(redoStack.isEmpty)
            editorIcon("square.stack.3d.up", title: "Layers") { saveAll(forceThumbnail: false); showLayers = true }
            editorIcon("circle.fill", title: "Color") { showColorPicker = true }.foregroundStyle(color)
            Menu {
                Button("PNG") { exportImage(format: "png") }
                Button("JPEG") { exportImage(format: "jpg") }
                Button("TIFF") { exportImage(format: "tiff") }
                Button("PDF") { exportImage(format: "pdf") }
                Divider()
                Button("DreamByte Canvas (.cnvs)") { exportCNVS() }
                if animationEnabled {
                    Button("Animated GIF") { exportGIF() }
                }
            } label: { Image(systemName: "square.and.arrow.up").font(.title3).padding(.horizontal, 10) }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(DBSurface(style: surfaceStyle, cornerRadius: 0))
        .overlay(alignment: .bottom) { Rectangle().fill(DBTheme.blue.opacity(0.65)).frame(height: 1) }
    }

    private func editorIcon(_ symbol: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(width: 42, height: 38)
        }.accessibilityLabel(title)
    }

    private var leftControls: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                Text("\(Int(brushSize))").font(.caption2.monospacedDigit())
                DBVerticalSlider(value:$brushSize,range:1...64).frame(width:30,height:116)
                Text("SIZE").font(.system(size: 8, weight: .bold)).tracking(1)
            }
            Divider().overlay(DBTheme.line)
            VStack(spacing: 6) {
                Text("\(Int(opacity))%").font(.caption2.monospacedDigit())
                DBVerticalSlider(value:$opacity,range:1...100).frame(width:30,height:116)
                Text("OPACITY").font(.system(size: 8, weight: .bold)).tracking(1)
            }
            Circle()
                .fill(color.opacity(opacity / 100))
                .frame(width: min(max(CGFloat(brushSize), 3), 34),
                       height: min(max(CGFloat(brushSize), 3), 34))
                .overlay(Circle().stroke(.white.opacity(0.35)))
                .frame(height: 36)
                .accessibilityLabel("Brush size preview")
            Spacer()
            Button { clear() } label: { Image(systemName: "trash").font(.title3) }
                .disabled(strokes.isEmpty || isLayerLocked)
                .accessibilityLabel("Clear layer")
            Button { undo() } label: { Image(systemName: "arrow.uturn.backward").font(.title3) }
        }
        .padding(9).frame(width: 66)
        .background(DBSurface(style: surfaceStyle, cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(DBTheme.line))
    }

    private var rightTools: some View {
        VStack(spacing: 12) {
            toolButton(.brush)
            toolButton(.smudge)
            toolButton(.eraser)
            toolButton(.eyedropper)
            Divider().overlay(DBTheme.line)
            Button { saveAll(forceThumbnail: false); showLayers = true } label: {
                Image(systemName: "square.stack.3d.up").font(.title3).frame(width: 42, height: 42)
            }
            colorDropButton
            Spacer()
            Text("DB").font(.system(size: 10, weight: .black, design: .rounded)).foregroundStyle(DBTheme.ice.opacity(0.7))
        }
        .padding(8).frame(width: 62)
        .background(DBSurface(style: surfaceStyle, cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(DBTheme.line))
    }

    private func toolButton(_ item: DrawingTool) -> some View {
        Image(systemName: item.symbol).font(.system(size: 18))
            .foregroundStyle(tool == item ? .white : .white.opacity(0.65))
            .frame(width: 42, height: 42)
            .background(tool == item ? DBTheme.blue.opacity(0.8) : .white.opacity(0.05), in: RoundedRectangle(cornerRadius: 11))
            .contentShape(Rectangle())
            .onTapGesture {
                if tool == item && (item == .brush || item == .eraser) {
                    brushLibraryForEraser = item == .eraser
                    showBrushLibrary = true
                } else {
                    if item == .eyedropper { previousTool = tool }
                    if tool != item {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    tool = item
                }
            }
            .onLongPressGesture(minimumDuration: 0.45) {
                if item == .brush || item == .eraser || item == .smudge {
                    brushLibraryForEraser = item == .eraser
                    showBrushLibrary = true
                }
            }
            .gesture(DragGesture(minimumDistance: 24).onEnded { value in
                if value.translation.width < -24 && (item == .brush || item == .eraser || item == .smudge) {
                    brushLibraryForEraser = item == .eraser
                    showBrushLibrary = true
                }
            })
            .accessibilityLabel(item.rawValue)
    }

    /// Color swatch: tap opens the picker, drag onto the canvas ColorDrops.
    private var colorDropButton: some View {
        Circle().fill(color).frame(width: 25, height: 25).padding(8)
            .background(Circle().stroke(.white.opacity(0.3), lineWidth: 2))
            .offset(colorDragOffset)
            .contentShape(Circle())
            .onTapGesture { showColorPicker = true }
            .gesture(DragGesture(minimumDistance: 12, coordinateSpace: .named("editor"))
                .onChanged { value in colorDragOffset = value.translation }
                .onEnded { value in
                    colorDragOffset = .zero
                    colorDrop(atEditorPoint: value.location)
                })
            .accessibilityLabel("Color. Drag onto the canvas to fill.")
    }

    // MARK: Drawing surface

    private var drawingSurface: some View {
        GeometryReader { proxy in
            ZStack {
                DBTheme.panel
                Canvas { context, size in
                    // Viewport transform (pinch zoom + two-finger pan) around
                    // the surface center, then document -> surface scaling.
                    context.translateBy(x: size.width / 2 + viewportOffset.width,
                                        y: size.height / 2 + viewportOffset.height)
                    context.scaleBy(x: viewportScale, y: viewportScale)
                    context.translateBy(x: -size.width / 2, y: -size.height / 2)
                    context.scaleBy(x: size.width / CGFloat(canvasWidth),
                                    y: size.height / CGFloat(canvasHeight))
                    context.fill(Path(CGRect(x: 0, y: 0, width: CGFloat(canvasWidth),
                                             height: CGFloat(canvasHeight))),
                                 with: .color(backgroundColor))
                    drawLayers(in: &context)
                    if symmetryOn {
                        var guide = Path()
                        guide.move(to: CGPoint(x: CGFloat(canvasWidth) / 2, y: 0))
                        guide.addLine(to: CGPoint(x: CGFloat(canvasWidth) / 2, y: CGFloat(canvasHeight)))
                        context.stroke(guide, with: .color(DBTheme.blue.opacity(0.5)),
                                       style: StrokeStyle(lineWidth: max(CGFloat(canvasWidth) / size.width / viewportScale, 1), dash: [8, 8]))
                    }
                    if !selectionPoints.isEmpty {
                        var shape = Path()
                        if selectionKind == .rectangle, let first = selectionPoints.first, let last = selectionPoints.last {
                            shape.addRect(CGRect(x: min(first.x, last.x), y: min(first.y, last.y),
                                                 width: abs(last.x - first.x), height: abs(last.y - first.y)))
                        } else {
                            shape.move(to: selectionPoints[0])
                            for point in selectionPoints.dropFirst() { shape.addLine(to: point) }
                            shape.closeSubpath()
                        }
                        context.stroke(shape, with: .color(DBTheme.blue),
                                       style: StrokeStyle(lineWidth: max(CGFloat(canvasWidth) / size.width / viewportScale * 1.5, 1.5), dash: [10, 6]))
                    }
                }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in dragChanged(value, surfaceSize: proxy.size) }
                    .onEnded { value in dragEnded(value, surfaceSize: proxy.size) })
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.55, maximumDistance: 12)
                    .onEnded { _ in handleLongPress() })
                MultiFingerTapObserver(isActive: !showLayers && !showActions && !showAdjustments && !transformActive && !showBrushLibrary && !showColorPicker && !showGestureControls,
                                       onTwoFingerTap: { performGestureAction(gestureSettings.twoFingerTap) },
                                       onThreeFingerTap: { performGestureAction(gestureSettings.threeFingerTap) })
                    .allowsHitTesting(false)
                ViewportGestureObserver(
                    isActive: !showLayers && !showActions && !showAdjustments && !transformActive && !showBrushLibrary && !showColorPicker && !showGestureControls,
                    onBegan: { viewportGestureBegan() },
                    onChanged: { scale, translation, center in
                        viewportGestureChanged(scale: scale, translation: translation,
                                               center: center, surfaceSize: proxy.size)
                    },
                    onEnded: { viewportGestureEnded() })
                    .allowsHitTesting(false)
                if strokes.isEmpty && activeStroke == nil && !hasAnyLayerImage {
                    VStack(spacing: 8) {
                        Image(systemName: "scribble.variable").font(.system(size: 36, weight: .ultraLight))
                        Text("Your canvas").font(.headline)
                        Text("Draw with touch or Apple Pencil").font(.caption)
                    }.foregroundStyle(.black.opacity(0.25)).allowsHitTesting(false)
                }
                if !selectedStrokeIDs.isEmpty {
                    VStack {
                        Spacer()
                        HStack(spacing: 12) {
                            Text("\(selectedStrokeIDs.count) strokes selected").font(.caption.weight(.semibold))
                            Button("Delete", role: .destructive) { deleteSelection() }
                            Button("Done") { selectedStrokeIDs.removeAll() }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.bottom, 14)
                    }
                }
                if isViewportTransformed {
                    VStack {
                        HStack {
                            Spacer()
                            Button { resetViewport() } label: {
                                Label("\(Int((viewportScale * 100).rounded()))% · Reset",
                                      systemImage: "arrow.up.left.and.arrow.down.right")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }
                    .padding(12)
                }
                if transformActive {
                    transformOverlay(surfaceSize: proxy.size)
                }
                if selectionKind != nil {
                    VStack {
                        Text(selectionKind == .rectangle ? "Drag a rectangle around strokes" : "Draw around strokes")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.top, 12)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.black.opacity(0.12)))
            .padding(8)
            .frame(width: proxy.size.width, height: proxy.size.height)
            .onAppear { canvasFrame = proxy.frame(in: .named("editor")) }
            .onChange(of: proxy.size) { _, _ in canvasFrame = proxy.frame(in: .named("editor")) }
        }
        .background(DBTheme.panel, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(DBTheme.line))
        .onPencilDoubleTap { _ in performGestureAction(gestureSettings.pencilDoubleTap) }
        .onPencilSqueeze { phase in
            if case .ended = phase { performGestureAction(gestureSettings.pencilSqueeze) }
        }
    }

    /// Draws every visible layer in real order; the selected layer uses the
    /// live strokes (plus the active stroke) in its own position. In
    /// animation mode only the current frame (plus onion skins) is drawn.
    private func drawLayers(in context: inout GraphicsContext) {
        guard let document else {
            for stroke in strokes { drawStroke(stroke, in: context) }
            if let activeStroke { drawStroke(activeStroke, in: context) }
            return
        }
        let selectedIndex = document.layers.firstIndex(where: { $0.id == document.selectedLayerID }) ?? 0
        for (index, layer) in document.layers.enumerated() where layer.isVisible {
            var layerOpacity = layer.opacity
            if animationEnabled {
                if index == selectedIndex {
                    // Current frame, full strength.
                } else if onionSkinOn && !isPlaying && abs(index - selectedIndex) == 1 {
                    layerOpacity = onionSkinOpacity
                } else {
                    continue
                }
            }
            var layerContext = context
            layerContext.opacity = layerOpacity
            layerContext.blendMode = LayerBlendMode.of(layer).swiftUI
            layerContext.drawLayer { inner in
                if layer.isClippingMask, index > 0, !animationEnabled {
                    let below = document.layers[index - 1]
                    var clip = Path()
                    if below.imagePNG != nil {
                        clip.addRect(CGRect(x: 0, y: 0, width: CGFloat(canvasWidth),
                                            height: CGFloat(canvasHeight)))
                    }
                    for stroke in layerStrokes(below, document: document) where !stroke.erased {
                        clip.addPath(stroke.silhouettePath)
                    }
                    inner.clip(to: clip)
                }
                if layer.id == document.selectedLayerID && transformActive {
                    // Live visual-transform preview around the bounds center.
                    inner.translateBy(x: transformCenter.x + transformOffset.width,
                                      y: transformCenter.y + transformOffset.height)
                    inner.rotate(by: Angle(radians: transformRotation))
                    inner.scaleBy(x: transformScaleX, y: transformScaleY)
                    inner.translateBy(x: -transformCenter.x, y: -transformCenter.y)
                }
                if layer.id == document.selectedLayerID, let preview = adjustmentPreviewImage {
                    // Live HSB/blur preview replaces image + strokes while the
                    // adjustments sheet is open; nothing is saved until Apply.
                    inner.draw(Image(uiImage: preview),
                               in: CGRect(x: 0, y: 0, width: CGFloat(canvasWidth),
                                          height: CGFloat(canvasHeight)))
                } else if let image = layerImages[layer.id] {
                    inner.draw(Image(uiImage: image),
                               in: CGRect(x: 0, y: 0, width: CGFloat(canvasWidth),
                                          height: CGFloat(canvasHeight)))
                }
                if layer.id == document.selectedLayerID && adjustmentPreviewImage == nil {
                    for stroke in strokes { drawStroke(stroke, in: inner) }
                    if let activeStroke {
                        drawStroke(activeStroke, in: inner)
                        if symmetryOn { drawStroke(mirrored(activeStroke), in: inner) }
                    }
                } else if !(layer.id == document.selectedLayerID && adjustmentPreviewImage != nil) {
                    for stroke in layerStrokes(layer, document: document) {
                        drawStroke(stroke, in: inner)
                    }
                }
            }
        }
    }

    private func layerStrokes(_ layer: CanvasLayer, document: CanvasDocument) -> [Stroke] {
        if layer.id == document.selectedLayerID { return strokes }
        return layer.strokes.map {
            CanvasStore.editorStroke($0, layerOpacity: 1, width: canvasWidth, height: canvasHeight)
        }
    }

    private func mirrored(_ stroke: Stroke) -> Stroke {
        var copy = stroke
        copy.id = UUID()
        copy.points = stroke.points.map { CGPoint(x: CGFloat(canvasWidth) - $0.x, y: $0.y) }
        return copy
    }

    /// Maps a point in canvas (surface) coordinates to document pixels,
    /// inverting the viewport zoom/pan transform used when rendering.
    private func documentPoint(_ location: CGPoint, surfaceSize: CGSize) -> CGPoint {
        let contentSize = CGSize(width: max(surfaceSize.width - 16, 1),
                                 height: max(surfaceSize.height - 16, 1))
        let center = CGPoint(x: contentSize.width / 2, y: contentSize.height / 2)
        let unzoomed = CGPoint(
            x: center.x + (location.x - center.x - viewportOffset.width) / viewportScale,
            y: center.y + (location.y - center.y - viewportOffset.height) / viewportScale)
        return CGPoint(x: unzoomed.x / contentSize.width * CGFloat(canvasWidth),
                       y: unzoomed.y / contentSize.height * CGFloat(canvasHeight))
    }

    /// Inverse of documentPoint: document pixels to surface coordinates
    /// (including the 8 pt padding around the canvas), for overlay handles.
    private func surfacePoint(_ point: CGPoint, surfaceSize: CGSize) -> CGPoint {
        let contentSize = CGSize(width: max(surfaceSize.width - 16, 1),
                                 height: max(surfaceSize.height - 16, 1))
        let center = CGPoint(x: contentSize.width / 2, y: contentSize.height / 2)
        let unzoomed = CGPoint(x: point.x / CGFloat(canvasWidth) * contentSize.width,
                               y: point.y / CGFloat(canvasHeight) * contentSize.height)
        return CGPoint(
            x: 8 + center.x + (unzoomed.x - center.x) * viewportScale + viewportOffset.width,
            y: 8 + center.y + (unzoomed.y - center.y) * viewportScale + viewportOffset.height)
    }

    // MARK: Viewport zoom and pan

    private func viewportGestureBegan() {
        viewportGestureActive = true
        viewportGestureStartScale = viewportScale
        viewportGestureStartOffset = viewportOffset
        viewportGestureAnchor = nil
        // A second finger means zoom/pan, not drawing: cancel the stroke
        // the first finger may have started (and its undo entry).
        if activeStroke != nil {
            activeStroke = nil
            if activeStrokeUndoPushed { _ = undoStack.popLast() }
            activeStrokeUndoPushed = false
        }
        selectionPoints.removeAll()
    }

    private func viewportGestureChanged(scale: CGFloat, translation: CGSize,
                                        center: CGPoint, surfaceSize: CGSize) {
        guard viewportGestureActive else { return }
        let contentSize = CGSize(width: max(surfaceSize.width - 16, 1),
                                 height: max(surfaceSize.height - 16, 1))
        let surfaceCenter = CGPoint(x: contentSize.width / 2, y: contentSize.height / 2)
        // Anchor: the unzoomed surface point under the pinch center when the
        // gesture started must stay under the (moving) pinch center.
        if viewportGestureAnchor == nil {
            viewportGestureAnchor = CGPoint(
                x: surfaceCenter.x + (center.x - surfaceCenter.x - viewportGestureStartOffset.width)
                    / viewportGestureStartScale,
                y: surfaceCenter.y + (center.y - surfaceCenter.y - viewportGestureStartOffset.height)
                    / viewportGestureStartScale)
        }
        guard let anchor = viewportGestureAnchor else { return }
        let newScale = min(max(viewportGestureStartScale * scale, 0.5), 8)
        viewportScale = newScale
        // The pinch center already moves with a two-finger pan, so the pan
        // translation is not added again (that would double the movement).
        _ = translation
        viewportOffset = CGSize(
            width: center.x - surfaceCenter.x - (anchor.x - surfaceCenter.x) * newScale,
            height: center.y - surfaceCenter.y - (anchor.y - surfaceCenter.y) * newScale)
        clampViewportOffset(contentSize: contentSize)
    }

    private func viewportGestureEnded() {
        viewportGestureActive = false
        viewportGestureAnchor = nil
        // The one-finger drag gesture also ends around now; ignore its tail
        // so lifting fingers after a pinch does not leave a dot.
        suppressDrawingUntil = Date().addingTimeInterval(0.25)
        if viewportScale <= 0.51 {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                viewportScale = 1
                viewportOffset = .zero
            }
        }
    }

    private func clampViewportOffset(contentSize: CGSize) {
        let maxX = contentSize.width * viewportScale * 0.75
        let maxY = contentSize.height * viewportScale * 0.75
        viewportOffset.width = min(max(viewportOffset.width, -maxX), maxX)
        viewportOffset.height = min(max(viewportOffset.height, -maxY), maxY)
    }

    private func resetViewport() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            viewportScale = 1
            viewportOffset = .zero
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func dragChanged(_ value: DragGesture.Value, surfaceSize: CGSize) {
        guard !transformActive, !isPlaying else { return }
        guard !viewportGestureActive, Date() >= suppressDrawingUntil else { return }
        let point = documentPoint(value.location, surfaceSize: surfaceSize)
        let scale = Double(canvasWidth) / Double(max(surfaceSize.width - 16, 1)) / Double(viewportScale)

        if selectionKind != nil {
            selectionPoints.append(point)
            lastDocumentPoint = point
            return
        }
        if !selectedStrokeIDs.isEmpty {
            if let last = lastDocumentPoint {
                let delta = CGPoint(x: point.x - last.x, y: point.y - last.y)
                if delta != .zero {
                    for index in strokes.indices where selectedStrokeIDs.contains(strokes[index].id) {
                        strokes[index].points = strokes[index].points.map {
                            CGPoint(x: $0.x + delta.x, y: $0.y + delta.y)
                        }
                    }
                }
            } else {
                pushUndo()
            }
            lastDocumentPoint = point
            return
        }
        if tool == .eyedropper {
            pickColor(at: point, radius: max(brushSize * scale * 3, 30))
            lastDocumentPoint = point
            return
        }
        guard !isLayerLocked else { return }

        if activeStroke == nil {
            strokeStartTime = Date()
            anchorPoint = point
            lastSignificantMoveTime = Date()
            switch tool {
            case .brush, .eraser:
                pushUndo()
                activeStrokeUndoPushed = true
                let erase = tool == .eraser
                activeStroke = Stroke(points: [point], color: erase ? .white : color,
                                      width: CGFloat(erase ? brushSize * 2.4 * scale : brushSize * scale),
                                      erased: erase, opacity: opacity / 100, brush: brush)
            case .smudge:
                if let sampled = sampleColor(at: point, radius: brushSize * scale * 2.2) {
                    pushUndo()
                    activeStrokeUndoPushed = true
                    activeStroke = Stroke(points: [point], color: sampled,
                                          width: CGFloat(brushSize * 1.8 * scale),
                                          erased: false, opacity: 0.28, brush: .watercolor)
                }
            case .eyedropper:
                break
            }
        } else {
            if streamlineOn, let last = activeStroke?.points.last {
                // Streamline: pull each new point toward the finger instead
                // of jumping to it, and drop sub-pixel jitter. QuickShape's
                // hold-still detection still uses the raw point below.
                let distance = hypot(point.x - last.x, point.y - last.y)
                if distance > CGFloat(scale) * 0.35 {
                    let pull: CGFloat = 0.55
                    activeStroke?.points.append(CGPoint(
                        x: last.x + (point.x - last.x) * pull,
                        y: last.y + (point.y - last.y) * pull))
                }
            } else {
                activeStroke?.points.append(point)
            }
            if tool == .smudge, let sampled = sampleColor(at: point, radius: brushSize * scale * 2.2),
               let current = activeStroke?.color {
                activeStroke?.color = mixedColor(current, sampled, fraction: 0.35)
            }
            if let anchor = anchorPoint,
               hypot(point.x - anchor.x, point.y - anchor.y) > CGFloat(canvasWidth) * 0.01 {
                anchorPoint = point
                lastSignificantMoveTime = Date()
            }
        }
        lastDocumentPoint = point
    }

    private func dragEnded(_ value: DragGesture.Value, surfaceSize: CGSize) {
        defer { lastDocumentPoint = nil }
        guard !viewportGestureActive, Date() >= suppressDrawingUntil else {
            activeStroke = nil
            return
        }
        if selectionKind != nil {
            finishSelection()
            return
        }
        if !selectedStrokeIDs.isEmpty {
            saveAll(forceThumbnail: false)
            return
        }
        if tool == .eyedropper {
            tool = previousTool == .eyedropper ? .brush : previousTool
            return
        }
        guard var finished = activeStroke else { return }
        activeStroke = nil
        activeStrokeUndoPushed = false
        if streamlineOn, tool == .brush || tool == .eraser || tool == .smudge {
            let endPoint = documentPoint(value.location, surfaceSize: surfaceSize)
            if let last = finished.points.last,
               hypot(endPoint.x - last.x, endPoint.y - last.y) > 1 {
                finished.points.append(endPoint)
            }
        }
        if tool == .brush, shouldQuickShape(finished) {
            finished.points = quickShapePoints(finished.points)
        }
        if selectedLayer?.alphaLocked == true, !finished.erased {
            finished.points = alphaLockFiltered(finished)
            if finished.points.isEmpty {
                _ = undoStack.popLast()
                return
            }
        }
        strokes.append(finished)
        if symmetryOn { strokes.append(mirrored(finished)) }
        if tool == .brush { recordRecentColor(color) }
    }

    private func handleLongPress() {
        // Cancel the dot the drag gesture started, then run the assigned action.
        guard !viewportGestureActive else { return }
        if activeStroke != nil {
            activeStroke = nil
            if activeStrokeUndoPushed { _ = undoStack.popLast() }
            activeStrokeUndoPushed = false
        }
        if gestureSettings.longPress == .eyedropper, let point = lastDocumentPoint {
            pickColor(at: point, radius: max(CGFloat(canvasWidth) * 0.04, 30))
        } else {
            performGestureAction(gestureSettings.longPress)
        }
    }

    private func performGestureAction(_ action: GestureAction) {
        switch action {
        case .undo: undo()
        case .redo: redo()
        case .clearLayer: clear()
        case .eyedropper:
            if let point = lastDocumentPoint {
                pickColor(at: point, radius: max(CGFloat(canvasWidth) * 0.04, 30))
            } else {
                previousTool = tool
                tool = .eyedropper
            }
        case .toggleEraser:
            tool = tool == .eraser ? .brush : .eraser
        case .none:
            break
        }
    }

    // MARK: Color sampling (smudge and eyedropper)

    /// Color of the nearest visible stroke point within the radius, searching
    /// top layers first. Returns nil when there is no paint underneath.
    private func sampleColor(at point: CGPoint, radius: Double) -> Color? {
        guard let document else { return nil }
        for layer in document.layers.reversed() where layer.isVisible {
            var best: (distance: CGFloat, color: Color)?
            for stroke in layerStrokes(layer, document: document) where !stroke.erased {
                for strokePoint in stroke.points {
                    let distance = hypot(strokePoint.x - point.x, strokePoint.y - point.y)
                    if distance <= CGFloat(radius) + stroke.width / 2,
                       distance < (best?.distance ?? .greatestFiniteMagnitude) {
                        best = (distance, stroke.color)
                    }
                }
            }
            if let best { return best.color }
            if let image = layerImages[layer.id],
               point.x >= 0, point.y >= 0,
               point.x <= CGFloat(canvasWidth), point.y <= CGFloat(canvasHeight),
               let pixel = DocumentRenderer.samplePixel(image,
                                                        normalizedX: point.x / CGFloat(canvasWidth),
                                                        normalizedY: point.y / CGFloat(canvasHeight)) {
                return pixel
            }
        }
        return nil
    }

    private func pickColor(at point: CGPoint, radius: Double) {
        color = sampleColor(at: point, radius: radius) ?? backgroundColor
        recordRecentColor(color)
    }

    private func recordRecentColor(_ newColor: Color) {
        let entry = DBColor(newColor)
        recentColors.removeAll {
            abs($0.r - entry.r) < 0.01 && abs($0.g - entry.g) < 0.01 && abs($0.b - entry.b) < 0.01
        }
        recentColors.insert(entry, at: 0)
        if recentColors.count > 14 { recentColors = Array(recentColors.prefix(14)) }
        CanvasStore.saveRecentColors(recentColors)
    }

    // MARK: QuickShape, alpha lock, selection, ColorDrop

    private func shouldQuickShape(_ stroke: Stroke) -> Bool {
        guard stroke.points.count >= 4,
              let start = strokeStartTime, let lastMove = lastSignificantMoveTime else { return false }
        return Date().timeIntervalSince(lastMove) > 0.4 && Date().timeIntervalSince(start) > 0.5
    }

    private func quickShapePoints(_ points: [CGPoint]) -> [CGPoint] {
        guard let first = points.first, let last = points.last else { return points }
        let xs = points.map(\.x), ys = points.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 0
        let minY = ys.min() ?? 0, maxY = ys.max() ?? 0
        let width = maxX - minX, height = maxY - minY
        let diagonal = max(hypot(width, height), 1)
        let closed = hypot(last.x - first.x, last.y - first.y) < diagonal * 0.22
        if closed {
            let aspect = width / max(height, 1)
            if aspect > 0.65 && aspect < 1.55 {
                // Ellipse inscribed in the bounding box.
                let center = CGPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2)
                return (0...48).map { step in
                    let angle = CGFloat(step) / 48 * 2 * .pi
                    return CGPoint(x: center.x + cos(angle) * width / 2,
                                   y: center.y + sin(angle) * height / 2)
                }
            }
            return [CGPoint(x: minX, y: minY), CGPoint(x: maxX, y: minY),
                    CGPoint(x: maxX, y: maxY), CGPoint(x: minX, y: maxY),
                    CGPoint(x: minX, y: minY)]
        }
        // Open shape: straighten to a line if it roughly follows one.
        let lineLength = max(hypot(last.x - first.x, last.y - first.y), 1)
        let maxDeviation = points.map { point -> CGFloat in
            abs((last.y - first.y) * point.x - (last.x - first.x) * point.y
                + last.x * first.y - last.y * first.x) / lineLength
        }.max() ?? 0
        if maxDeviation < diagonal * 0.12 {
            return [first, last]
        }
        return points
    }

    /// Alpha lock approximation: keep only the new points that land on paint
    /// already present in this layer.
    private func alphaLockFiltered(_ stroke: Stroke) -> [CGPoint] {
        if selectedLayer?.imagePNG != nil { return stroke.points }
        let existing = strokes.filter { !$0.erased }
        guard !existing.isEmpty else { return [] }
        return stroke.points.filter { point in
            existing.contains { other in
                other.points.contains { otherPoint in
                    hypot(otherPoint.x - point.x, otherPoint.y - point.y)
                        <= (other.width + stroke.width) / 2
                }
            }
        }
    }

    private func startSelection(_ kind: SelectionKind) {
        selectedStrokeIDs.removeAll()
        selectionPoints.removeAll()
        selectionKind = kind
    }

    private func finishSelection() {
        defer {
            selectionKind = nil
            selectionPoints.removeAll()
        }
        guard selectionPoints.count >= 2 else { return }
        let kind = selectionKind
        selectedStrokeIDs = Set(strokes.filter { stroke in
            stroke.points.contains { point in
                if kind == .rectangle, let first = selectionPoints.first, let last = selectionPoints.last {
                    let rect = CGRect(x: min(first.x, last.x), y: min(first.y, last.y),
                                      width: abs(last.x - first.x), height: abs(last.y - first.y))
                    return rect.contains(point)
                }
                return pointInPolygon(point, polygon: selectionPoints)
            }
        }.map(\.id))
    }

    private func pointInPolygon(_ point: CGPoint, polygon: [CGPoint]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        var previous = polygon[polygon.count - 1]
        for current in polygon {
            if (current.y > point.y) != (previous.y > point.y) {
                let intersectX = (previous.x - current.x) * (point.y - current.y)
                    / (previous.y - current.y) + current.x
                if point.x < intersectX { inside.toggle() }
            }
            previous = current
        }
        return inside
    }

    private func deleteSelection() {
        guard !isLayerLocked else { return }
        pushUndo()
        strokes.removeAll { selectedStrokeIDs.contains($0.id) }
        selectedStrokeIDs.removeAll()
    }

    private func colorDrop(atEditorPoint editorPoint: CGPoint) {
        guard canvasFrame.width > 16, canvasFrame.height > 16 else { return }
        let local = CGPoint(x: editorPoint.x - canvasFrame.minX - 8,
                            y: editorPoint.y - canvasFrame.minY - 8)
        guard local.x >= 0, local.y >= 0,
              local.x <= canvasFrame.width - 16, local.y <= canvasFrame.height - 16 else { return }
        let point = documentPoint(local, surfaceSize: canvasFrame.size)
        // Fill the topmost closed shape on the current layer containing the drop.
        if !isLayerLocked,
           let shape = strokes.reversed().first(where: { stroke in
               guard !stroke.erased, !stroke.filled, stroke.points.count >= 3,
                     let first = stroke.points.first, let last = stroke.points.last else { return false }
               let closed = hypot(last.x - first.x, last.y - first.y)
                   < max(stroke.width * 2, CGFloat(canvasWidth) * 0.02)
               return closed && pointInPolygon(point, polygon: stroke.points)
           }) {
            pushUndo()
            strokes.append(Stroke(points: shape.points, color: color, width: shape.width,
                                  opacity: opacity / 100, brush: brush, filled: true))
            recordRecentColor(color)
            return
        }
        // Otherwise the drop becomes the canvas background color.
        guard var doc = document else { return }
        let c = rgbaComponents(color)
        doc.backgroundRGBA = [Double(c.r), Double(c.g), Double(c.b), Double(c.a)]
        document = doc
        saveAll(forceThumbnail: true)
    }

    // MARK: Visual transform (handles over the canvas)

    private enum TransformHandle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, rotate, move
        /// Position in bounds space: -1...1 on each axis.
        var unit: CGPoint {
            switch self {
            case .topLeft: return CGPoint(x: -1, y: -1)
            case .top: return CGPoint(x: 0, y: -1)
            case .topRight: return CGPoint(x: 1, y: -1)
            case .right: return CGPoint(x: 1, y: 0)
            case .bottomRight: return CGPoint(x: 1, y: 1)
            case .bottom: return CGPoint(x: 0, y: 1)
            case .bottomLeft: return CGPoint(x: -1, y: 1)
            case .left: return CGPoint(x: -1, y: 0)
            case .rotate: return CGPoint(x: 0, y: -1)
            case .move: return .zero
            }
        }
        var isCorner: Bool { unit.x != 0 && unit.y != 0 }
    }

    private func beginVisualTransform() {
        guard !isLayerLocked, !transformActive else { return }
        isPlaying = false
        let bounds: CGRect
        if selectedLayer?.imagePNG != nil {
            bounds = CGRect(x: 0, y: 0, width: CGFloat(canvasWidth), height: CGFloat(canvasHeight))
        } else {
            let points = strokes.flatMap(\.points)
            guard let first = points.first else { return }
            var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
            for point in points {
                minX = min(minX, point.x); maxX = max(maxX, point.x)
                minY = min(minY, point.y); maxY = max(maxY, point.y)
            }
            let pad = max(CGFloat(canvasWidth) * 0.02, 12)
            bounds = CGRect(x: minX - pad, y: minY - pad,
                            width: max(maxX - minX + pad * 2, 40),
                            height: max(maxY - minY + pad * 2, 40))
        }
        transformBounds = bounds
        transformCenter = CGPoint(x: bounds.midX, y: bounds.midY)
        transformOffset = .zero
        transformScaleX = 1
        transformScaleY = 1
        transformRotation = 0
        transformDragStart = nil
        selectedStrokeIDs.removeAll()
        selectionKind = nil
        withAnimation(.easeInOut(duration: 0.18)) { transformActive = true }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func cancelVisualTransform() {
        transformActive = false
        transformDragStart = nil
    }

    /// Applies the visual transform to the selected layer's strokes and image.
    private func applyVisualTransform() {
        guard transformActive else { return }
        transformActive = false
        transformDragStart = nil
        let isIdentity = transformOffset == .zero && transformScaleX == 1
            && transformScaleY == 1 && transformRotation == 0
        guard !isIdentity else { return }
        syncDocument()
        guard var doc = document else { return }
        undoStack.append(UndoEntry(layerID: doc.selectedLayerID, strokes: strokes,
                                   documentSnapshot: doc))
        redoStack.removeAll()
        let center = transformCenter
        let cosR = CGFloat(cos(transformRotation))
        let sinR = CGFloat(sin(transformRotation))
        func map(_ point: CGPoint) -> CGPoint {
            let local = CGPoint(x: (point.x - center.x) * transformScaleX,
                                y: (point.y - center.y) * transformScaleY)
            return CGPoint(x: center.x + transformOffset.width + local.x * cosR - local.y * sinR,
                           y: center.y + transformOffset.height + local.x * sinR + local.y * cosR)
        }
        let widthFactor = (abs(transformScaleX) + abs(transformScaleY)) / 2
        for index in strokes.indices {
            strokes[index].points = strokes[index].points.map(map)
            strokes[index].width = max(strokes[index].width * widthFactor, 0.1)
        }
        let layerIndex = doc.layers.firstIndex(where: { $0.id == doc.selectedLayerID }) ?? 0
        if doc.layers.indices.contains(layerIndex),
           let image = layerImages[doc.layers[layerIndex].id] {
            let size = CGSize(width: CGFloat(canvasWidth), height: CGFloat(canvasHeight))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let renderer = UIGraphicsImageRenderer(size: size, format: format)
            let transformed = renderer.image { rendererContext in
                let cg = rendererContext.cgContext
                cg.translateBy(x: center.x + transformOffset.width,
                               y: center.y + transformOffset.height)
                cg.rotate(by: CGFloat(transformRotation))
                cg.scaleBy(x: transformScaleX, y: transformScaleY)
                cg.translateBy(x: -center.x, y: -center.y)
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            doc.layers[layerIndex].imagePNG = transformed.pngData()
            document = doc
            refreshLayerImages(doc)
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        saveAll(forceThumbnail: true)
    }

    /// Document-space position of a transform handle under current params.
    private func transformHandlePoint(_ handle: TransformHandle) -> CGPoint {
        let half = CGSize(width: transformBounds.width / 2, height: transformBounds.height / 2)
        var local = CGPoint(x: handle.unit.x * half.width * transformScaleX,
                            y: handle.unit.y * half.height * transformScaleY)
        if handle == .rotate {
            local.y -= max(CGFloat(canvasHeight) * 0.07, 36) / max(abs(transformScaleY), 0.2)
        }
        let cosR = CGFloat(cos(transformRotation))
        let sinR = CGFloat(sin(transformRotation))
        return CGPoint(x: transformCenter.x + transformOffset.width + local.x * cosR - local.y * sinR,
                       y: transformCenter.y + transformOffset.height + local.x * sinR + local.y * cosR)
    }

    private func transformDragChanged(_ handle: TransformHandle, location: CGPoint,
                                      surfaceSize: CGSize) {
        // Gesture location is in "editor" coordinates; convert to surface
        // coordinates (which include the 8 pt canvas padding).
        let local = CGPoint(x: location.x - canvasFrame.minX,
                            y: location.y - canvasFrame.minY)
        let point = documentPoint(CGPoint(x: local.x - 8, y: local.y - 8),
                                  surfaceSize: surfaceSize)
        if transformDragStart == nil {
            transformDragStart = TransformDragStart(offset: transformOffset,
                                                    scaleX: transformScaleX,
                                                    scaleY: transformScaleY,
                                                    rotation: transformRotation,
                                                    startPoint: point)
        }
        guard let start = transformDragStart else { return }
        let center = CGPoint(x: transformCenter.x + start.offset.width,
                             y: transformCenter.y + start.offset.height)
        switch handle {
        case .move:
            transformOffset = CGSize(width: start.offset.width + point.x - start.startPoint.x,
                                     height: start.offset.height + point.y - start.startPoint.y)
        case .rotate:
            let startAngle = atan2(start.startPoint.y - center.y, start.startPoint.x - center.x)
            let angle = atan2(point.y - center.y, point.x - center.x)
            transformRotation = start.rotation + Double(angle - startAngle)
        case .topLeft, .topRight, .bottomRight, .bottomLeft:
            // Uniform scale from distance to center, keeping the sign (flips).
            let startDistance = max(hypot(start.startPoint.x - center.x,
                                          start.startPoint.y - center.y), 1)
            let distance = hypot(point.x - center.x, point.y - center.y)
            let factor = min(max(distance / startDistance, 0.05), 20)
            transformScaleX = start.scaleX * factor
            transformScaleY = start.scaleY * factor
        case .left, .right, .top, .bottom:
            // Free scale along one axis, measured in rotated local space.
            let cosR = CGFloat(cos(start.rotation))
            let sinR = CGFloat(sin(start.rotation))
            func localX(_ p: CGPoint) -> CGFloat {
                (p.x - center.x) * cosR + (p.y - center.y) * sinR
            }
            func localY(_ p: CGPoint) -> CGFloat {
                -(p.x - center.x) * sinR + (p.y - center.y) * cosR
            }
            if handle == .left || handle == .right {
                let startValue = localX(start.startPoint)
                if abs(startValue) > 1 {
                    let factor = min(max(localX(point) / startValue, 0.05), 20)
                    transformScaleX = start.scaleX * factor
                }
            } else {
                let startValue = localY(start.startPoint)
                if abs(startValue) > 1 {
                    let factor = min(max(localY(point) / startValue, 0.05), 20)
                    transformScaleY = start.scaleY * factor
                }
            }
        }
    }

    @ViewBuilder
    private func transformOverlay(surfaceSize: CGSize) -> some View {
        ZStack {
            // Dimmed frame + interior move handle.
            let corners = [TransformHandle.topLeft, .topRight, .bottomRight, .bottomLeft]
                .map { surfacePoint(transformHandlePoint($0), surfaceSize: surfaceSize) }
            Path { path in
                guard let first = corners.first else { return }
                path.move(to: first)
                for corner in corners.dropFirst() { path.addLine(to: corner) }
                path.closeSubpath()
            }
            .fill(DBTheme.blue.opacity(0.08))
            .overlay(
                Path { path in
                    guard let first = corners.first else { return }
                    path.move(to: first)
                    for corner in corners.dropFirst() { path.addLine(to: corner) }
                    path.closeSubpath()
                }
                .stroke(DBTheme.blue, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            )
            .contentShape(Path { path in
                guard let first = corners.first else { return }
                path.move(to: first)
                for corner in corners.dropFirst() { path.addLine(to: corner) }
                path.closeSubpath()
            })
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("editor"))
                .onChanged { value in
                    transformDragChanged(.move, location: value.location, surfaceSize: surfaceSize)
                }
                .onEnded { _ in transformDragStart = nil })
            // Rotation stem.
            let topPoint = surfacePoint(transformHandlePoint(.top), surfaceSize: surfaceSize)
            let rotatePoint = surfacePoint(transformHandlePoint(.rotate), surfaceSize: surfaceSize)
            Path { path in
                path.move(to: topPoint)
                path.addLine(to: rotatePoint)
            }
            .stroke(DBTheme.blue.opacity(0.7), lineWidth: 1.5)
            ForEach(TransformHandle.allCases.filter { $0 != .move }, id: \.self) { handle in
                let position = surfacePoint(transformHandlePoint(handle), surfaceSize: surfaceSize)
                Group {
                    if handle == .rotate {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(DBTheme.blue, in: Circle())
                    } else {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(.white)
                            .frame(width: handle.isCorner ? 16 : 13,
                                   height: handle.isCorner ? 16 : 13)
                            .overlay(RoundedRectangle(cornerRadius: 3).stroke(DBTheme.blue, lineWidth: 2))
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .position(position)
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("editor"))
                    .onChanged { value in
                        transformDragChanged(handle, location: value.location,
                                             surfaceSize: surfaceSize)
                    }
                    .onEnded { _ in transformDragStart = nil })
            }
            // Apply / Cancel / Flip bar.
            VStack {
                Spacer()
                HStack(spacing: 10) {
                    Button("Cancel") { cancelVisualTransform() }
                    Button { transformScaleX *= -1 } label: {
                        Image(systemName: "arrow.left.and.right")
                    }
                    .accessibilityLabel("Flip horizontal")
                    Button { transformScaleY *= -1 } label: {
                        Image(systemName: "arrow.up.and.down")
                    }
                    .accessibilityLabel("Flip vertical")
                    Button("Apply") { applyVisualTransform() }
                        .fontWeight(.semibold)
                }
                .buttonStyle(.plain)
                .font(.subheadline)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .padding(.bottom, 14)
            }
        }
    }

    // MARK: Animation mode (layers as frames)

    private var animationBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 14) {
                Button {
                    isPlaying.toggle()
                    if !isPlaying { saveAll(forceThumbnail: false) }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.title3)
                        .frame(width: 36, height: 32)
                }
                .accessibilityLabel(isPlaying ? "Pause" : "Play")
                HStack(spacing: 6) {
                    Text("\(Int(animationFPS)) FPS").font(.caption.monospacedDigit())
                    Stepper("", value: $animationFPS, in: 1...24, step: 1)
                        .labelsHidden()
                        .onChange(of: animationFPS) { _, _ in persistAnimationState() }
                }
                Toggle(isOn: $onionSkinOn) {
                    Text("Onion").font(.caption.weight(.semibold))
                }
                .toggleStyle(.switch)
                .fixedSize()
                .onChange(of: onionSkinOn) { _, _ in persistAnimationState() }
                if onionSkinOn {
                    Slider(value: $onionSkinOpacity, in: 0.05...0.9,
                           onEditingChanged: { editing in
                               if !editing { persistAnimationState() }
                           })
                    .frame(width: 90)
                        .accessibilityLabel("Onion skin opacity")
                }
                Spacer()
                Button { addFrame() } label: {
                    Label("Frame", systemImage: "plus").font(.caption.weight(.semibold))
                }
                .disabled((document?.layers.count ?? 0) >= (document?.maximumLayers ?? 1))
                Button { exportGIF() } label: {
                    Label("GIF", systemImage: "square.and.arrow.up").font(.caption.weight(.semibold))
                }
            }
            .buttonStyle(.plain)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let document {
                        ForEach(Array(document.layers.enumerated()), id: \.element.id) { index, layer in
                            frameCell(index: index, layer: layer, document: document)
                        }
                    }
                }
                .padding(.horizontal, 2)
            }
            .frame(height: 64)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(DBSurface(style: surfaceStyle, cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(DBTheme.line))
        .padding(.horizontal, 10).padding(.bottom, 10)
    }

    @ViewBuilder
    private func frameCell(index: Int, layer: CanvasLayer, document: CanvasDocument) -> some View {
        let isCurrent = document.selectedLayerID == layer.id
        VStack(spacing: 3) {
            Group {
                if let thumbnail = frameThumbnails[layer.id] {
                    Image(uiImage: thumbnail).resizable().scaledToFill()
                } else {
                    Rectangle().fill(.white)
                }
            }
            .frame(width: 72, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .stroke(isCurrent ? DBTheme.blue : .white.opacity(0.25),
                        lineWidth: isCurrent ? 2.5 : 1))
            Text("\(index + 1)").font(.caption2.monospacedDigit())
                .foregroundStyle(isCurrent ? DBTheme.ice : .secondary)
        }
        .contentShape(Rectangle())
        .onTapGesture { selectFrame(layer.id) }
        .contextMenu {
            Button("Duplicate frame") { duplicateFrame(layer.id) }
            Button("Delete frame", role: .destructive) { deleteFrame(layer.id) }
                .disabled(document.layers.count <= 1)
        }
    }

    private func selectFrame(_ layerID: UUID) {
        guard document?.selectedLayerID != layerID else { return }
        // Sync live strokes into the outgoing frame first, or the next save
        // would write them into the incoming frame.
        syncDocument()
        guard var doc = document,
              doc.layers.contains(where: { $0.id == layerID }) else { return }
        doc.selectedLayerID = layerID
        document = doc
        strokes = editorStrokes(for: doc)
        if !isPlaying { saveAll(forceThumbnail: false) }
    }

    private func advanceFrame() {
        guard let doc = document, !doc.layers.isEmpty else { return }
        let index = doc.layers.firstIndex(where: { $0.id == doc.selectedLayerID }) ?? 0
        selectFrame(doc.layers[(index + 1) % doc.layers.count].id)
    }

    private func addFrame() {
        saveAll(forceThumbnail: false)
        guard var doc = document, doc.layers.count < doc.maximumLayers else { return }
        let selectedIndex = doc.layers.firstIndex(where: { $0.id == doc.selectedLayerID })
            ?? (doc.layers.count - 1)
        let layer = CanvasLayer(name: "Frame \(doc.layers.count + 1)")
        doc.layers.insert(layer, at: min(selectedIndex + 1, doc.layers.count))
        doc.selectedLayerID = layer.id
        document = doc
        strokes = []
        saveAll(forceThumbnail: true)
    }

    private func duplicateFrame(_ layerID: UUID) {
        saveAll(forceThumbnail: false)
        guard var doc = document, doc.layers.count < doc.maximumLayers,
              let index = doc.layers.firstIndex(where: { $0.id == layerID }) else { return }
        var copy = doc.layers[index]
        copy.id = UUID()
        copy.name = copy.name + " copy"
        copy.strokes = copy.strokes.map { var stroke = $0; stroke.id = UUID(); return stroke }
        doc.layers.insert(copy, at: index + 1)
        doc.selectedLayerID = copy.id
        document = doc
        strokes = editorStrokes(for: doc)
        saveAll(forceThumbnail: true)
    }

    private func deleteFrame(_ layerID: UUID) {
        guard var doc = document, doc.layers.count > 1 else { return }
        doc.removeLayer(layerID)
        document = doc
        strokes = editorStrokes(for: doc)
        saveAll(forceThumbnail: true)
    }

    private func exportGIF() {
        saveAll(forceThumbnail: false)
        guard let document,
              let data = DocumentRenderer.animatedGIF(document, fps: animationFPS) else { return }
        onExport(SharePayload(data: data))
    }

    // MARK: Sheets

    private var colorPickerSheet: some View {
        NavigationStack {
            VStack(alignment:.leading,spacing:14){
                ColorPicker("Custom color",selection:$color,supportsOpacity:false)
                Text("PREDEFINED COLORS").font(.caption.bold()).foregroundStyle(.secondary)
                LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:7),spacing:10){ForEach(Array(DBPalette.colors.enumerated()),id:\.offset){_,c in Button { color = c } label: { Circle().fill(c).frame(width:30,height:30) } }}
                if !recentColors.isEmpty {
                    Text("RECENT").font(.caption.bold()).foregroundStyle(.secondary)
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:7),spacing:10){ForEach(Array(recentColors.enumerated()),id:\.offset){_,c in Button { color = c.color } label: { Circle().fill(c.color).frame(width:30,height:30).overlay(Circle().stroke(.white.opacity(0.25))) } }}
                }
                HStack{Text("FAVORITES").font(.caption.bold());Spacer();Button("Save current"){let c=DBColor(color);favoriteColors.append(c);CanvasStore.saveFavorites(favoriteColors)}}
                LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:7),spacing:10){ForEach(Array(favoriteColors.enumerated()),id:\.offset){i,c in Button { color = c.color } label: { Circle().fill(c.color).frame(width:30,height:30) }.contextMenu { Button("Remove",role:.destructive) { favoriteColors.remove(at:i); CanvasStore.saveFavorites(favoriteColors) } } }}
                Spacer(minLength:0)
            }.padding(24).navigationTitle("Color").toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){showColorPicker=false}}}
        }.presentationDetents([.medium])
    }

    private var actionsSheet: some View {
        NavigationStack {
            List {
                Section("Canvas") {
                    Button { showActions = false; showCanvasInfo = true } label: {
                        Label("Canvas information", systemImage: "info.circle")
                    }
                    Button { flipCanvas(horizontal: true); showActions = false } label: {
                        Label("Flip canvas horizontal", systemImage: "arrow.left.and.right")
                    }
                    Button { flipCanvas(horizontal: false); showActions = false } label: {
                        Label("Flip canvas vertical", systemImage: "arrow.up.and.down")
                    }
                    Toggle(isOn: $symmetryOn) {
                        Label("Vertical symmetry", systemImage: "square.split.2x1")
                    }
                    Button { rotateCanvas(clockwise: true); showActions = false } label: {
                        Label("Rotate canvas 90° clockwise", systemImage: "rotate.right")
                    }
                    Button { rotateCanvas(clockwise: false); showActions = false } label: {
                        Label("Rotate canvas 90° counterclockwise", systemImage: "rotate.left")
                    }
                    if isViewportTransformed {
                        Button { resetViewport(); showActions = false } label: {
                            Label("Reset zoom", systemImage: "arrow.up.left.and.arrow.down.right")
                        }
                    }
                }
                Section("Add") {
                    Button { showActions = false; showInsertPhoto = true } label: {
                        Label("Insert photo", systemImage: "photo.on.rectangle")
                    }
                    Button { showActions = false; showAddText = true } label: {
                        Label("Add text", systemImage: "textformat")
                    }
                }
                Section("Layer") {
                    Button { undo(); showActions = false } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                        .disabled(undoStack.isEmpty)
                    Button { redo(); showActions = false } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                        .disabled(redoStack.isEmpty)
                    Button(role: .destructive) { clear(); showActions = false } label: {
                        Label("Clear layer", systemImage: "trash")
                    }
                    .disabled(isLayerLocked)
                }
                Section("Animation") {
                    Toggle(isOn: $animationEnabled) {
                        Label("Animation mode", systemImage: "film.stack")
                    }
                    .onChange(of: animationEnabled) { _, enabled in
                        if !enabled { isPlaying = false }
                        persistAnimationState()
                        if let document { refreshFrameThumbnails(document) }
                        showActions = false
                    }
                    Text("Each layer becomes a frame. Playback, onion skin and GIF export live in the frame bar.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Preferences") {
                    Toggle(isOn: $streamlineOn) {
                        Label("Streamline stabilization", systemImage: "scribble.variable")
                    }
                    .onChange(of: streamlineOn) { _, newValue in
                        UserDefaults.standard.set(newValue, forKey: "dreambyte.canvas.streamline")
                    }
                    Button { showActions = false; showGestureControls = true } label: {
                        Label("Gesture controls", systemImage: "hand.tap")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DBTheme.navy)
            .navigationTitle("Actions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { showActions = false } } }
        }
        .presentationDetents([.medium, .large])
    }

    private var adjustmentsSheet: some View {
        NavigationStack {
            Form {
                Section("Hue, saturation, brightness") {
                    adjustmentSlider("Hue", value: $adjHue, range: -0.5...0.5)
                    adjustmentSlider("Saturation", value: $adjSaturation, range: -1...1)
                    adjustmentSlider("Brightness", value: $adjBrightness, range: -1...1)
                    Text("Applies to the selected layer, including its image.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Gaussian blur") {
                    HStack {
                        Slider(value: $adjBlur, in: 0...100).disabled(isLayerLocked)
                        Text("\(Int(adjBlur))%").font(.caption.monospacedDigit()).frame(width: 44)
                    }
                    Text("Pre-rendered blur over the selected layer, image included. Applying turns the layer into an image; undo brings the strokes back.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Layer opacity") {
                    HStack {
                        Slider(value: $adjLayerOpacity, in: 0...1)
                        Text("\(Int(adjLayerOpacity * 100))%").font(.caption.monospacedDigit()).frame(width: 44)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DBTheme.navy)
            .onChange(of: adjHue) { _, _ in updateAdjustmentPreview() }
            .onChange(of: adjSaturation) { _, _ in updateAdjustmentPreview() }
            .onChange(of: adjBrightness) { _, _ in updateAdjustmentPreview() }
            .onChange(of: adjBlur) { _, _ in updateAdjustmentPreview() }
            .navigationTitle("Adjustments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showAdjustments = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") { applyAdjustments(); showAdjustments = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func adjustmentSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline)
            Slider(value: value, in: range).disabled(isLayerLocked)
        }
    }

    // MARK: Editing operations

    /// Records the selected layer's current strokes before an edit.
    private func pushUndo() {
        guard let document else { return }
        undoStack.append(UndoEntry(layerID: document.selectedLayerID, strokes: strokes))
        redoStack.removeAll()
    }

    private func undo() {
        guard let entry = undoStack.popLast() else { return }
        applyHistory(entry, pushingTo: &redoStack, isUndo: true)
    }

    private func redo() {
        guard let entry = redoStack.popLast() else { return }
        applyHistory(entry, pushingTo: &undoStack, isUndo: false)
    }

    /// Applies one history entry. The current state of the entry's layer is
    /// pushed onto the opposite stack first, so undo/redo round-trip even
    /// across layer switches. Entries for deleted layers are discarded.
    private func applyHistory(_ entry: UndoEntry, pushingTo opposite: inout [UndoEntry], isUndo: Bool) {
        syncDocument()
        guard var doc = document else { return }
        if let snapshot = entry.documentSnapshot {
            opposite.append(UndoEntry(layerID: doc.selectedLayerID, strokes: strokes,
                                      documentSnapshot: doc))
            doc = snapshot
            document = doc
            refreshLayerImages(doc)
            strokes = editorStrokes(for: doc)
            loadAnimationState(from: doc)
            refreshFrameThumbnails(doc)
            viewportScale = 1
            viewportOffset = .zero
            try? CanvasDocumentStore.save(&doc)
            onCanvasSizeChanged(project.id, doc.width, doc.height)
            saveAll(forceThumbnail: true)
            return
        }
        guard doc.layers.contains(where: { $0.id == entry.layerID }) else {
            // Layer was deleted after this edit; drop the entry and try older.
            if isUndo { undo() } else { redo() }
            return
        }
        let currentStrokes: [Stroke]
        if entry.layerID == doc.selectedLayerID {
            currentStrokes = strokes
        } else if let layer = doc.layers.first(where: { $0.id == entry.layerID }) {
            currentStrokes = layer.strokes.map {
                CanvasStore.editorStroke($0, layerOpacity: 1, width: doc.width, height: doc.height)
            }
        } else {
            currentStrokes = []
        }
        opposite.append(UndoEntry(layerID: entry.layerID, strokes: currentStrokes))
        doc.selectedLayerID = entry.layerID
        document = doc
        strokes = entry.strokes
        saveAll(forceThumbnail: false)
    }

    private func clear() {
        guard !strokes.isEmpty, !isLayerLocked else { return }
        pushUndo()
        strokes.removeAll()
    }

    private func flipCanvas(horizontal: Bool) {
        saveAll(forceThumbnail: false)
        guard var doc = document else { return }
        undoStack.append(UndoEntry(layerID: doc.selectedLayerID, strokes: strokes,
                                   documentSnapshot: doc))
        redoStack.removeAll()
        for layerIndex in doc.layers.indices {
            for strokeIndex in doc.layers[layerIndex].strokes.indices {
                doc.layers[layerIndex].strokes[strokeIndex].points =
                    doc.layers[layerIndex].strokes[strokeIndex].points.map { point in
                        horizontal ? CanvasDocumentPoint(x: 1 - point.x, y: point.y)
                                   : CanvasDocumentPoint(x: point.x, y: 1 - point.y)
                    }
            }
        }
        for layerIndex in doc.layers.indices {
            if let data = doc.layers[layerIndex].imagePNG, let image = UIImage(data: data) {
                doc.layers[layerIndex].imagePNG = flippedImage(image, horizontal: horizontal).pngData()
            }
        }
        document = doc
        try? CanvasDocumentStore.save(&doc)
        reloadFromDisk()
        saveAll(forceThumbnail: true)
    }

    private func flippedImage(_ image: UIImage, horizontal: Bool) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { rendererContext in
            let cg = rendererContext.cgContext
            if horizontal {
                cg.translateBy(x: image.size.width, y: 0)
                cg.scaleBy(x: -1, y: 1)
            } else {
                cg.translateBy(x: 0, y: image.size.height)
                cg.scaleBy(x: 1, y: -1)
            }
            image.draw(at: .zero)
        }
    }

    // MARK: Adjustments (HSB + pre-rendered blur, image included)

    /// Renders the selected layer (image + strokes, without layer opacity)
    /// at preview resolution so slider changes can preview live.
    private func prepareAdjustmentPreview() {
        clearAdjustmentPreview()
        guard !isLayerLocked else { return }
        syncDocument()
        guard let doc = document,
              let layer = doc.layers.first(where: { $0.id == doc.selectedLayerID }) else { return }
        let longest = CGFloat(max(doc.width, doc.height))
        let scale = min(1, 1400 / max(longest, 1))
        adjustmentBaseImage = DocumentRenderer.renderLayer(layer, document: doc,
                                                           scale: scale, includeOpacity: false)
    }

    private func updateAdjustmentPreview() {
        guard let base = adjustmentBaseImage else { return }
        if adjHue == 0 && adjSaturation == 0 && adjBrightness == 0 && adjBlur == 0 {
            adjustmentPreviewImage = nil
            return
        }
        let previewScale = base.size.width / CGFloat(canvasWidth)
        adjustmentPreviewImage = DocumentRenderer.adjustedLayerImage(
            base, hue: adjHue, saturation: adjSaturation, brightness: adjBrightness,
            blurRadius: blurRadiusPixels * previewScale)
    }

    private func clearAdjustmentPreview() {
        adjustmentBaseImage = nil
        adjustmentPreviewImage = nil
    }

    /// Blur slider (0...100%) mapped to a Gaussian radius in document pixels.
    private var blurRadiusPixels: CGFloat {
        CGFloat(adjBlur) / 100 * CGFloat(min(canvasWidth, canvasHeight)) * 0.04
    }

    private func applyAdjustments() {
        syncDocument()
        guard var doc = document else { return }
        let index = doc.layers.firstIndex(where: { $0.id == doc.selectedLayerID }) ?? 0
        guard doc.layers.indices.contains(index) else { return }
        doc.layers[index].opacity = min(max(adjLayerOpacity, 0), 1)
        let hasHSB = adjHue != 0 || adjSaturation != 0 || adjBrightness != 0
        let hasBlur = adjBlur > 0
        if !isLayerLocked && (hasHSB || hasBlur) {
            if hasBlur || doc.layers[index].imagePNG != nil {
                // Rasterize image + strokes together so the filter reaches
                // the image too; full-document snapshot makes it undoable.
                undoStack.append(UndoEntry(layerID: doc.selectedLayerID, strokes: strokes,
                                           documentSnapshot: doc))
                redoStack.removeAll()
                let rendered = DocumentRenderer.renderLayer(doc.layers[index], document: doc,
                                                            scale: 1, includeOpacity: false)
                let adjusted = DocumentRenderer.adjustedLayerImage(
                    rendered, hue: adjHue, saturation: adjSaturation,
                    brightness: adjBrightness, blurRadius: blurRadiusPixels)
                doc.layers[index].imagePNG = adjusted.pngData()
                doc.layers[index].strokes = []
                document = doc
                refreshLayerImages(doc)
                strokes = []
            } else {
                // Strokes only: keep them vector, recolor in place.
                document = doc
                pushUndo()
                for strokeIndex in strokes.indices where !strokes[strokeIndex].erased {
                    strokes[strokeIndex].color = adjustedColor(strokes[strokeIndex].color)
                }
            }
        } else {
            document = doc
        }
        clearAdjustmentPreview()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        saveAll(forceThumbnail: true)
    }

    /// Rotates the whole canvas 90 degrees: dimensions swap, every stroke
    /// point and layer image rotates with it. Snapshot undo reverts it.
    private func rotateCanvas(clockwise: Bool) {
        saveAll(forceThumbnail: false)
        guard var doc = document else { return }
        undoStack.append(UndoEntry(layerID: doc.selectedLayerID, strokes: strokes,
                                   documentSnapshot: doc))
        redoStack.removeAll()
        for layerIndex in doc.layers.indices {
            for strokeIndex in doc.layers[layerIndex].strokes.indices {
                doc.layers[layerIndex].strokes[strokeIndex].points =
                    doc.layers[layerIndex].strokes[strokeIndex].points.map { point in
                        clockwise ? CanvasDocumentPoint(x: 1 - point.y, y: point.x)
                                  : CanvasDocumentPoint(x: point.y, y: 1 - point.x)
                    }
            }
            if let data = doc.layers[layerIndex].imagePNG, let image = UIImage(data: data) {
                doc.layers[layerIndex].imagePNG =
                    DocumentRenderer.rotatedImage(image, clockwise: clockwise).pngData()
            }
        }
        swap(&doc.width, &doc.height)
        document = doc
        refreshLayerImages(doc)
        strokes = editorStrokes(for: doc)
        viewportScale = 1
        viewportOffset = .zero
        try? CanvasDocumentStore.save(&doc)
        onCanvasSizeChanged(project.id, doc.width, doc.height)
        saveAll(forceThumbnail: true)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private func adjustedColor(_ color: Color) -> Color {
        let uiColor = UIColor(color)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 1
        guard uiColor.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else {
            return color
        }
        var newHue = hue + CGFloat(adjHue)
        newHue = newHue - floor(newHue)
        let newSaturation = min(max(saturation + CGFloat(adjSaturation), 0), 1)
        let newBrightness = min(max(brightness + CGFloat(adjBrightness), 0), 1)
        return Color(UIColor(hue: newHue, saturation: newSaturation, brightness: newBrightness, alpha: alpha))
    }

    /// Adds a full-canvas image as a new layer above the selected one and
    /// selects it, like Procreate's Insert Photo.
    private func addImageLayer(_ image: UIImage, name: String) {
        saveAll(forceThumbnail: false)
        guard var doc = document, doc.layers.count < doc.maximumLayers else { return }
        let layer = CanvasLayer(name: name, imagePNG: image.pngData())
        let selectedIndex = doc.layers.firstIndex(where: { $0.id == doc.selectedLayerID }) ?? (doc.layers.count - 1)
        doc.layers.insert(layer, at: min(selectedIndex + 1, doc.layers.count))
        doc.selectedLayerID = layer.id
        document = doc
        refreshLayerImages(doc)
        strokes = []
        saveAll(forceThumbnail: true)
    }

    private func insertPhoto(_ image: UIImage) {
        addImageLayer(image, name: "Imported image")
    }

    private func addText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, document != nil else { return }
        let size = CGSize(width: CGFloat(canvasWidth), height: CGFloat(canvasHeight))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let composite = renderer.image { _ in
            let fontSize = max(size.width * 0.08, 24)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: fontSize, weight: .bold),
                .foregroundColor: UIColor(color)
            ]
            let textSize = (trimmed as NSString).size(withAttributes: attributes)
            let origin = CGPoint(x: (size.width - textSize.width) / 2,
                                 y: (size.height - textSize.height) / 2)
            (trimmed as NSString).draw(at: origin, withAttributes: attributes)
        }
        addImageLayer(composite, name: "Text")
    }

    // MARK: Export

    private func exportCNVS() {
        saveAll(forceThumbnail: false)
        guard let document, let payload = SharePayload.cnvs(document: document, name: projectName.isEmpty ? project.name : projectName) else { return }
        onExport(payload)
    }

    private func exportImage(format: String) {
        saveAll(forceThumbnail: false)
        guard let document else { return }
        let image = DocumentRenderer.render(document, maxSide: nil)
        let data: Data?
        switch format {
        case "jpg": data = image.jpegData(compressionQuality: 0.92)
        case "tiff":
            // UIImage no tiene tiffRepresentation (eso es de NSImage en macOS);
            // en iOS el TIFF se codifica con ImageIO.
            if let cgImage = image.cgImage {
                let mutableData = NSMutableData()
                if let destination = CGImageDestinationCreateWithData(mutableData, UTType.tiff.identifier as CFString, 1, nil) {
                    CGImageDestinationAddImage(destination, cgImage, nil)
                    data = CGImageDestinationFinalize(destination) ? (mutableData as Data) : nil
                } else {
                    data = nil
                }
            } else {
                data = nil
            }
        case "pdf":
            let pdf = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: image.size.width, height: image.size.height))
            data = pdf.pdfData { context in
                context.beginPage()
                image.draw(in: CGRect(origin: .zero, size: image.size))
            }
        default: data = image.pngData()
        }
        if let data { onExport(SharePayload(data: data)) }
    }
}
private enum DBPalette { static let colors:[Color]=[.black,.white,.red,.orange,.yellow,.green,.mint,.cyan,.blue,.indigo,.purple,.pink,.brown,.gray] }
private struct DBVerticalSlider: View {
 @Binding var value:Double; let range:ClosedRange<Double>
 var body:some View { GeometryReader{g in let h=max(g.size.height,1);let f=min(max((value-range.lowerBound)/(range.upperBound-range.lowerBound),0),1)
 ZStack { Capsule().fill(.white.opacity(0.15)).frame(width:5);Capsule().fill(DBTheme.blue).frame(width:5).frame(height:h*CGFloat(f)).frame(maxHeight:.infinity,alignment:.bottom);Circle().fill(.white).frame(width:18,height:18).overlay(Circle().stroke(DBTheme.blue,lineWidth:2)).offset(y:CGFloat(0.5-f)*(h-18)) }
 .frame(maxWidth:.infinity,maxHeight:.infinity).contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{v in let x=min(max(1-Double(v.location.y/h),0),1);value=range.lowerBound+x*(range.upperBound-range.lowerBound)}) } }
}

// MARK: - Layers

private struct LayersSheet: View {
    let projectID: UUID
    let width: Int
    let height: Int
    let onSelect: (UUID) -> Void
    let onAdd: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var document: CanvasDocument?
    /// Display order: top layer first (reverse of document order).
    @State private var displayLayers: [CanvasLayer] = []
    @State private var renameTarget: UUID?
    @State private var renameText = ""
    @State private var expandedLayerID: UUID?

    private func reload() {
        document = CanvasStore.loadDocument(projectID, width: width, height: height)
        displayLayers = Array((document?.layers ?? []).reversed())
    }

    var body: some View {
        NavigationStack {
            List {
                if let document {
                    Section {
                        ForEach(displayLayers) { layer in
                            layerRow(layer, document: document)
                                .listRowBackground(
                                    document.selectedLayerID == layer.id
                                        ? DBTheme.blue.opacity(0.28)
                                        : Color.clear
                                )
                        }
                        .onMove { source, destination in
                            displayLayers.move(fromOffsets: source, toOffset: destination)
                            CanvasStore.setLayerOrder(projectID,
                                                      orderedIDs: Array(displayLayers.reversed()).map(\.id))
                            reload()
                        }
                        .deleteDisabled(true)
                    } header: {
                        Text("\(document.layers.count) / \(document.maximumLayers) layers")
                    } footer: {
                        Text("Tap a layer to select it. Drag the handle to reorder. Long-press a layer for duplicate, merge, lock, alpha lock and clipping mask.")
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Layers")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { onAdd(); reload() } label: { Image(systemName: "plus") }
                        .disabled((document?.layers.count ?? 0) >= (document?.maximumLayers ?? 1))
                }
            }
            .onAppear(perform: reload)
            .alert("Rename layer", isPresented: Binding(get: { renameTarget != nil },
                                                        set: { if !$0 { renameTarget = nil } })) {
                TextField("Layer name", text: $renameText)
                Button("Cancel", role: .cancel) { renameTarget = nil }
                Button("Save") {
                    if let id = renameTarget {
                        CanvasStore.renameLayer(projectID, layerID: id, name: renameText)
                    }
                    renameTarget = nil
                    reload()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func layerRow(_ layer: CanvasLayer, document: CanvasDocument) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    CanvasStore.setLayerVisibility(projectID, layerID: layer.id, visible: !layer.isVisible)
                    reload()
                } label: {
                    Image(systemName: layer.isVisible ? "eye" : "eye.slash")
                        .foregroundStyle(layer.isVisible ? DBTheme.ice : .secondary)
                        .frame(width: 28)
                }
                .buttonStyle(.plain)
                if let data = layer.imagePNG, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 36, height: 36)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(.white.opacity(0.2)))
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(layer.name)
                            .font(.body.weight(document.selectedLayerID == layer.id ? .semibold : .regular))
                        if layer.locked {
                            Image(systemName: "lock.fill").font(.caption2).foregroundStyle(DBTheme.ice)
                        }
                        if layer.alphaLocked {
                            Image(systemName: "a.square").font(.caption2).foregroundStyle(DBTheme.ice)
                        }
                        if layer.isClippingMask {
                            Image(systemName: "arrow.turn.down.right").font(.caption2).foregroundStyle(DBTheme.ice)
                        }
                        Text(LayerBlendMode.of(layer).letter)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(DBTheme.ice)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(DBTheme.blue.opacity(0.35), in: RoundedRectangle(cornerRadius: 4))
                    }
                    Text(layer.imagePNG != nil
                         ? "Image · \(layer.strokes.count) strokes · \(Int(layer.opacity * 100))%"
                         : "\(layer.strokes.count) strokes · \(Int(layer.opacity * 100))%")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if document.selectedLayerID == layer.id {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(DBTheme.blue)
                }
                Button {
                    expandedLayerID = expandedLayerID == layer.id ? nil : layer.id
                } label: {
                    Image(systemName: expandedLayerID == layer.id ? "chevron.up" : "chevron.down")
                        .font(.caption).foregroundStyle(.secondary).frame(width: 28)
                }
                .buttonStyle(.plain)
            }
            if expandedLayerID == layer.id {
                HStack(spacing: 10) {
                    Text("Opacity").font(.caption).foregroundStyle(.secondary)
                    Slider(value: Binding(
                        get: { layer.opacity },
                        set: { CanvasStore.setLayerOpacity(projectID, layerID: layer.id, opacity: $0); reload() }
                    ), in: 0...1)
                    Text("\(Int(layer.opacity * 100))%").font(.caption.monospacedDigit()).frame(width: 40)
                }
                HStack(spacing: 10) {
                    Text("Blend").font(.caption).foregroundStyle(.secondary)
                    Menu {
                        ForEach(LayerBlendMode.allCases) { mode in
                            Button {
                                CanvasStore.setLayerBlendMode(projectID, layerID: layer.id,
                                                              mode: mode.rawValue)
                                reload()
                            } label: {
                                if LayerBlendMode.of(layer) == mode {
                                    Label(mode.name, systemImage: "checkmark")
                                } else {
                                    Text(mode.name)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(LayerBlendMode.of(layer).name).font(.subheadline)
                            Image(systemName: "chevron.up.chevron.down").font(.caption2)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(DBTheme.blue.opacity(0.25), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            // Select in place; the sheet stays open until Done.
            onSelect(layer.id)
            reload()
        }
        .contextMenu {
            Button("Rename") { renameTarget = layer.id; renameText = layer.name }
            Button("Duplicate") { CanvasStore.duplicateLayer(projectID, layerID: layer.id); reload() }
            Button("Merge down") { CanvasStore.mergeLayerDown(projectID, layerID: layer.id); reload() }
                .disabled(document.layers.first?.id == layer.id)
            Button("Move up") { CanvasStore.moveLayer(projectID, layerID: layer.id, offset: 1); reload() }
            Button("Move down") { CanvasStore.moveLayer(projectID, layerID: layer.id, offset: -1); reload() }
            Divider()
            Button(layer.locked ? "Unlock" : "Lock") {
                CanvasStore.toggleLayerFlag(projectID, layerID: layer.id, flag: "lock"); reload()
            }
            Button(layer.alphaLocked ? "Alpha lock off" : "Alpha lock") {
                CanvasStore.toggleLayerFlag(projectID, layerID: layer.id, flag: "alpha"); reload()
            }
            Button(layer.isClippingMask ? "Clipping mask off" : "Clipping mask") {
                CanvasStore.toggleLayerFlag(projectID, layerID: layer.id, flag: "clip"); reload()
            }
            Divider()
            Button("Delete", role: .destructive) {
                CanvasStore.removeLayer(projectID, layerID: layer.id); reload()
            }
            .disabled(document.layers.count <= 1)
        }
    }
}

// MARK: - Sharing

private struct SharePayload: Identifiable {
    let id = UUID()
    let items: [Any]
    init(data: Data) { items = [data] }
    init(url: URL) { items = [url] }

    /// Writes the document to a temporary "<name>.cnvs" file for sharing.
    static func cnvs(document: CanvasDocument, name: String) -> SharePayload? {
        guard let data = try? CanvasDocumentStore.encode(document) else { return nil }
        let safeName = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fileName = (safeName.isEmpty ? "Untitled Artwork" : safeName) + ".cnvs"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try data.write(to: url, options: .atomic)
            return SharePayload(url: url)
        } catch {
            return nil
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
