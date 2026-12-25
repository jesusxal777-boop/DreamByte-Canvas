import SwiftUI
import UIKit
import UniformTypeIdentifiers
import ImageIO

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
}
private struct ProjectArchive: Codable { var id:UUID; var name:String; var width:Int; var height:Int; var tint:DBColor; var preview:Data?; var updated:Date }
private struct StrokeArchive: Codable { var id:UUID; var points:[CGPoint]; var color:DBColor; var width:CGFloat; var erased:Bool; var opacity:Double }
private enum CanvasStore {
 static let key="dreambyte.canvas.projects.v1", favoritesKey="dreambyte.canvas.favoriteColors.v1"
 static func strokeURL(_ id:UUID)->URL { let base=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]; let dir=base.appendingPathComponent("DreamByteCanvas",isDirectory:true); try? FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true); return dir.appendingPathComponent("\(id.uuidString).json") }
 static func loadProjects()->[CanvasProject]? { guard let d=UserDefaults.standard.data(forKey:key),let a=try? JSONDecoder().decode([ProjectArchive].self,from:d) else{return nil}; return a.map{CanvasProject(id:$0.id,name:$0.name,width:$0.width,height:$0.height,tint:$0.tint.color,preview:$0.preview.flatMap{UIImage(data:$0)},updated:$0.updated)} }
 static func saveProjects(_ p:[CanvasProject]) { let a=p.map{ProjectArchive(id:$0.id,name:$0.name,width:$0.width,height:$0.height,tint:DBColor($0.tint),preview:$0.preview?.pngData(),updated:$0.updated)}; if let d=try? JSONEncoder().encode(a){UserDefaults.standard.set(d,forKey:key)} }
 static func loadStrokes(_ id:UUID, width:Int, height:Int)->[Stroke] {
  if let document = try? CanvasDocumentStore.load(id:id),
     let layer = document.layers.first(where:{$0.id == document.selectedLayerID}) ?? document.layers.first {
   guard layer.isVisible else{return []}
   return layer.strokes.map { item in
    var stroke=Stroke(points:item.points.map{CGPoint(x:$0.x*Double(width),y:$0.y*Double(height))},color:Color(red:item.red,green:item.green,blue:item.blue).opacity(item.alpha),width:CGFloat(item.width),erased:item.isEraser,opacity:item.opacity*layer.opacity)
    stroke.id=item.id
    return stroke
   }
  }
  guard let d=try? Data(contentsOf:strokeURL(id)),let a=try? JSONDecoder().decode([StrokeArchive].self,from:d) else{return []}
  return a.map{var item=Stroke(points:$0.points,color:$0.color.color,width:$0.width,erased:$0.erased,opacity:$0.opacity);item.id=$0.id;return item}
 }
 static func loadOtherLayerStrokes(_ id:UUID,width:Int,height:Int)->[Stroke] {
  guard let document=try? CanvasDocumentStore.load(id:id) else{return []}
  return document.layers.filter{$0.isVisible && $0.id != document.selectedLayerID}.flatMap { layer in
   layer.strokes.map { item in
    var stroke=Stroke(points:item.points.map{CGPoint(x:$0.x*Double(width),y:$0.y*Double(height))},color:Color(red:item.red,green:item.green,blue:item.blue).opacity(item.alpha),width:CGFloat(item.width),erased:item.isEraser,opacity:item.opacity*layer.opacity)
    stroke.id=item.id; return stroke
   }
  }
 }
 static func saveStrokes(_ strokes:[Stroke],_ id:UUID,width:Int,height:Int) {
  var document=(try? CanvasDocumentStore.load(id:id)) ?? CanvasDocument(id:id,name:"Untitled Artwork",width:width,height:height)
  if document.layers.isEmpty { document.layers=[CanvasLayer(name:"Layer 1")]; document.selectedLayerID=document.layers[0].id }
  let index=document.layers.firstIndex(where:{$0.id == document.selectedLayerID}) ?? 0
  document.layers[index].strokes=strokes.map { stroke in
   let u=UIColor(stroke.color); var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=1;u.getRed(&r,green:&g,blue:&b,alpha:&a)
   return CanvasDocumentStroke(id:stroke.id,points:stroke.points.map{CanvasDocumentPoint(x:Double($0.x)/Double(max(width,1)),y:Double($0.y)/Double(max(height,1)))},red:Double(r),green:Double(g),blue:Double(b),alpha:Double(a),width:Double(stroke.width),opacity:stroke.opacity,brush:"pencil",isEraser:stroke.erased)
  }
  try? CanvasDocumentStore.save(&document)
 }
 static func duplicateDocument(from source:UUID,to destination:UUID,name:String) {
  do { try CanvasDocumentStore.duplicate(source,newID:destination,newName:name) }
  catch { var doc=CanvasDocument(id:destination,name:name,width:1024,height:1024); try? CanvasDocumentStore.save(&doc) }
 }
 static func deleteDocument(_ id:UUID) { try? CanvasDocumentStore.delete(id:id) }
 static func loadDocument(_ id:UUID,width:Int,height:Int)->CanvasDocument {
  (try? CanvasDocumentStore.load(id:id)) ?? CanvasDocument(id:id,name:"Untitled Artwork",width:width,height:height)
 }
 static func addLayer(_ id:UUID,width:Int,height:Int)->Bool {
  var doc=loadDocument(id,width:width,height:height)
  guard doc.addLayer() else{return false}
  try? CanvasDocumentStore.save(&doc); return true
 }
 static func selectLayer(_ id:UUID,layerID:UUID) {
  var doc=loadDocument(id,width:1,height:1)
  guard doc.layers.contains(where:{$0.id == layerID}) else{return}
  doc.selectedLayerID=layerID; try? CanvasDocumentStore.save(&doc)
 }
 static func removeLayer(_ id:UUID,layerID:UUID) {
  var doc=loadDocument(id,width:1,height:1); doc.removeLayer(layerID); try? CanvasDocumentStore.save(&doc)
 }
 static func setLayerVisibility(_ id:UUID,layerID:UUID,visible:Bool) {
  var doc=loadDocument(id,width:1,height:1)
  guard let i=doc.layers.firstIndex(where:{$0.id == layerID}) else{return}
  doc.layers[i].isVisible=visible; try? CanvasDocumentStore.save(&doc)
 }
 static func renameLayer(_ id:UUID,layerID:UUID,name:String) {
  var doc=loadDocument(id,width:1,height:1)
  guard let i=doc.layers.firstIndex(where:{$0.id == layerID}),!name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{return}
  doc.layers[i].name=name.trimmingCharacters(in:.whitespacesAndNewlines); try? CanvasDocumentStore.save(&doc)
 }
 static func loadFavorites()->[DBColor] { guard let d=UserDefaults.standard.data(forKey:favoritesKey),let a=try? JSONDecoder().decode([DBColor].self,from:d) else{return []};return a }
 static func saveFavorites(_ a:[DBColor]) { if let d=try? JSONEncoder().encode(a){UserDefaults.standard.set(d,forKey:favoritesKey)} }
}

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

private struct Stroke: Identifiable {
    var id = UUID()
    var points: [CGPoint]
    var color: Color
    var width: CGFloat
    var erased: Bool = false
    var opacity: Double = 1

    var path: Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 1 {
            path.addLine(to: CGPoint(x: first.x + 0.2, y: first.y + 0.2))
        } else {
            for point in points.dropFirst() { path.addLine(to: point) }
        }
        return path
    }
}

private enum DrawingTool: String, CaseIterable {
    case brush = "Brush", smudge = "Smudge", eraser = "Eraser"
    var symbol: String {
        switch self {
        case .brush: return "paintbrush.pointed.fill"
        case .smudge: return "hand.draw.fill"
        case .eraser: return "eraser.fill"
        }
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
    @State private var showImporter = false
    @State private var surfaceStyle: SurfaceStyle = .classic
    @State private var exportItem: SharePayload?
    @State private var showPreview: CanvasProject?

    private var glass: Bool { surfaceStyle != .classic }

    var body: some View {
        Group {
            if let project = activeProject {
                DrawingEditorView(project: project, surfaceStyle: surfaceStyle, zoomNamespace: canvasZoom, onBack: { withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { activeProject = nil } }, onExport: { exportItem = $0 })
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
                projects.insert(project, at: 0)
                CanvasStore.saveProjects(projects)
                withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { activeProject = project }
                selectedIDs.removeAll()
                selectionMode = false
            }
        }
        .sheet(isPresented: $showAppearance) {
            AppearanceSheet(style: $surfaceStyle)
        }
        .sheet(item: $showPreview) { project in
            ProjectPreviewSheet(project: project) { withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { activeProject = project } }
        }
        .sheet(item: $exportItem) { item in
            ShareSheet(items: [item.data])
                .presentationDetents([.medium, .large])
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls {
                guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { continue }
                let size = image.size
                let project = CanvasProject(name: url.deletingPathExtension().lastPathComponent, width: Int(size.width), height: Int(size.height), tint: DBTheme.blue, preview: image)
                var document = CanvasDocument(id: project.id, name: project.name, width: project.width, height: project.height, importedImagePNG: image.pngData())
                try? CanvasDocumentStore.save(&document)
                projects.insert(project, at: 0)
            }
            CanvasStore.saveProjects(projects)
        }
    }

    private var gallery: some View {
        VStack(spacing: 0) {
            galleryHeader
            if selectionMode { selectionToolbar.transition(.move(edge: .top).combined(with: .opacity)) }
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
                Button { showAppearance = true } label: { Image(systemName: "slider.horizontal.3").font(.title3) }
                    .buttonStyle(.bordered)
                Menu {
                    Button { selectionMode = true } label: { Label("Select", systemImage: "checkmark.circle") }
                    Button { showImporter = true } label: { Label("Import", systemImage: "square.and.arrow.down") }
                    Button { showImporter = true } label: { Label("Photo", systemImage: "photo") }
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

    private func shareSelected() {
        guard let project = projects.first(where: { selectedIDs.contains($0.id) }) else { return }
        let image = project.preview ?? placeholderImage(color: project.tint)
        if let data = image.pngData() { exportItem = SharePayload(data: data) }
    }

    private func placeholderImage(color: Color) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 800))
        return renderer.image { context in
            UIColor(color).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 600, height: 800))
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
    var body: some View {
        VStack(spacing: 16) {
            Text(project.name).font(.title2.bold())
            if let image = project.preview {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 360)
            } else {
                RoundedRectangle(cornerRadius: 16).fill(project.tint.gradient).frame(height: 300)
                    .overlay(Image(systemName: "scribble.variable").font(.system(size: 54)).foregroundStyle(.white.opacity(0.7)))
            }
            Text("\(project.width) × \(project.height) px").foregroundStyle(.secondary)
            Button("Open artwork") { dismiss(); open() }.buttonStyle(.borderedProminent)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DBTheme.navy)
        .presentationDetents([.medium, .large])
    }
}

private struct DrawingEditorView: View {
    let project: CanvasProject
    let surfaceStyle: SurfaceStyle
    let zoomNamespace: Namespace.ID
    let onBack: () -> Void
    let onExport: (SharePayload) -> Void
    @State private var strokes: [Stroke] = []
    @State private var backgroundStrokes: [Stroke] = []
    @State private var activeStroke: Stroke?
    @State private var undoStack: [[Stroke]] = []
    @State private var redoStack: [[Stroke]] = []
    @State private var tool: DrawingTool = .brush
    @State private var color: Color = DBTheme.blue
    @State private var brushSize: Double = 8
    @State private var opacity: Double = 100
    @State private var showLayers = false
    @State private var showColorPicker = false
    @State private var favoriteColors=[DBColor]()
    @State private var showActions = false
    @State private var showWrench = false
    @State private var showSelection = false
    @State private var showTransform = false
    @State private var showExport = false

    private var glass: Bool { surfaceStyle != .classic }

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
        }
        .background(DBTheme.navy.ignoresSafeArea())
        .onAppear { strokes=CanvasStore.loadStrokes(project.id,width:project.width,height:project.height); backgroundStrokes=CanvasStore.loadOtherLayerStrokes(project.id,width:project.width,height:project.height); favoriteColors=CanvasStore.loadFavorites() }
        .onDisappear { CanvasStore.saveStrokes(strokes,project.id,width:project.width,height:project.height) }
        .onChange(of: strokes.count) { _,_ in CanvasStore.saveStrokes(strokes,project.id,width:project.width,height:project.height); backgroundStrokes=CanvasStore.loadOtherLayerStrokes(project.id,width:project.width,height:project.height) }
         .sheet(isPresented: $showLayers) {
            LayersSheet(projectID:project.id,width:project.width,height:project.height,onSelect:{ layerID in
                CanvasStore.saveStrokes(strokes,project.id,width:project.width,height:project.height)
                CanvasStore.selectLayer(project.id,layerID:layerID)
                strokes=CanvasStore.loadStrokes(project.id,width:project.width,height:project.height)
                backgroundStrokes=CanvasStore.loadOtherLayerStrokes(project.id,width:project.width,height:project.height)
                undoStack.removeAll(); redoStack.removeAll()
            },onAdd:{ _ = CanvasStore.addLayer(project.id,width:project.width,height:project.height) })
        }
        .sheet(isPresented: $showColorPicker) {
            NavigationStack {
                VStack(alignment:.leading,spacing:14){
 ColorPicker("Custom color",selection:$color,supportsOpacity:false)
 Text("PREDEFINED COLORS").font(.caption.bold()).foregroundStyle(.secondary)
 LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:7),spacing:10){ForEach(Array(DBPalette.colors.enumerated()),id:\.offset){_,c in Button { color = c } label: { Circle().fill(c).frame(width:30,height:30) } }}
 HStack{Text("FAVORITES").font(.caption.bold());Spacer();Button("Save current"){let c=DBColor(color);favoriteColors.append(c);CanvasStore.saveFavorites(favoriteColors)}}
 LazyVGrid(columns:Array(repeating:GridItem(.flexible()),count:7),spacing:10){ForEach(Array(favoriteColors.enumerated()),id:\.offset){i,c in Button { color = c.color } label: { Circle().fill(c.color).frame(width:30,height:30) }.contextMenu { Button("Remove",role:.destructive) { favoriteColors.remove(at:i); CanvasStore.saveFavorites(favoriteColors) } } }}
 Spacer(minLength:0)
}.padding(24).navigationTitle("Color").toolbar{ToolbarItem(placement:.confirmationAction){Button("Done"){showColorPicker=false}}}
            }.presentationDetents([.medium])
        }
        .confirmationDialog("Export artwork", isPresented: $showExport, titleVisibility: .visible) {
            Button("PNG") { exportImage(format: "png") }
            Button("JPEG") { exportImage(format: "jpg") }
            Button("TIFF") { exportImage(format: "tiff") }
            Button("PDF") { exportImage(format: "pdf") }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Choose an export format. Layered PSD and animation formats will be added in a later milestone.") }
        .confirmationDialog("Canvas actions", isPresented: $showActions, titleVisibility: .visible) {
            Button("Undo") { undo() }
            Button("Redo") { redo() }
            Button("Clear canvas", role: .destructive) { clear() }
        }
        .confirmationDialog("Adjustments", isPresented: $showWrench, titleVisibility: .visible) {
            Button("Canvas information") {}
            Button("Flip horizontal") {}
            Button("Flip vertical") {}
        }
        .confirmationDialog("Selection tools", isPresented: $showSelection, titleVisibility: .visible) {
            Button("Automatic selection") {}
            Button("Freehand selection") {}
            Button("Rectangle selection") {}
        }
        .confirmationDialog("Transform", isPresented: $showTransform, titleVisibility: .visible) {
            Button("Uniform transform") {}
            Button("Freeform transform") {}
        }
    }

    private var editorTopBar: some View {
        HStack(spacing: 0) {
            Button(action: onBack) { Label("Gallery", systemImage: "chevron.left").font(.subheadline.weight(.semibold)) }
                .frame(minWidth: 88, alignment: .leading)
            editorIcon("wrench.and.screwdriver", title: "Actions") { showActions = true }
            editorIcon("wand.and.stars", title: "Adjustments") { showWrench = true }
            editorIcon("scribble.variable", title: "Selection") { showSelection = true }
            editorIcon("arrow.up.left.and.arrow.down.right", title: "Transform") { showTransform = true }
            Spacer(minLength: 10)
            Text(project.name).font(.subheadline.weight(.medium)).lineLimit(1).foregroundStyle(.white.opacity(0.72))
            Spacer(minLength: 10)
            Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(undoStack.isEmpty)
            Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }.disabled(redoStack.isEmpty)
            editorIcon("square.stack.3d.up", title: "Layers") { showLayers = true }
            editorIcon("circle.fill", title: "Color") { showColorPicker = true }.foregroundStyle(color)
            Menu {
                Button("PNG") { exportImage(format: "png") }
                Button("JPEG") { exportImage(format: "jpg") }
                Button("TIFF") { exportImage(format: "tiff") }
                Button("PDF") { exportImage(format: "pdf") }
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
            Spacer()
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
            Divider().overlay(DBTheme.line)
            Button { showLayers = true } label: { Image(systemName: "square.stack.3d.up").font(.title3).frame(width: 42, height: 42) }
            Button { showColorPicker = true } label: {
                Circle().fill(color).frame(width: 25, height: 25).padding(8)
                    .background(Circle().stroke(.white.opacity(0.3), lineWidth: 2))
            }
            Spacer()
            Text("DB").font(.system(size: 10, weight: .black, design: .rounded)).foregroundStyle(DBTheme.ice.opacity(0.7))
        }
        .padding(8).frame(width: 62)
        .background(DBSurface(style: surfaceStyle, cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(DBTheme.line))
    }

    private func toolButton(_ item: DrawingTool) -> some View {
        Button { tool = item } label: {
            Image(systemName: item.symbol).font(.system(size: 18))
                .foregroundStyle(tool == item ? .white : .white.opacity(0.65))
                .frame(width: 42, height: 42)
                .background(tool == item ? DBTheme.blue.opacity(0.8) : .white.opacity(0.05), in: RoundedRectangle(cornerRadius: 11))
        }
    }

    private var drawingSurface: some View {
        GeometryReader { proxy in
            ZStack {
                Color.white
                if let image = project.preview {
                    Image(uiImage: image).resizable().scaledToFit().allowsHitTesting(false)
                }
                Canvas { context, size in
                    context.scaleBy(x:size.width/CGFloat(max(project.width,1)),y:size.height/CGFloat(max(project.height,1)))
                    for stroke in backgroundStrokes + strokes {
                        context.blendMode = stroke.erased ? .clear : .normal
                        context.stroke(stroke.path, with: .color(stroke.color.opacity(stroke.opacity)), style: StrokeStyle(lineWidth: stroke.width, lineCap: .round, lineJoin: .round))
                        context.blendMode = .normal
                    }
                    if let activeStroke {
                        context.stroke(activeStroke.path, with: .color(activeStroke.color.opacity(activeStroke.opacity)), style: StrokeStyle(lineWidth: activeStroke.width, lineCap: .round, lineJoin: .round))
                    }
                }
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if activeStroke == nil {
                            undoStack.append(strokes)
                            redoStack.removeAll()
                            let erase = tool == .eraser
                            let scale = Double(project.width) / Double(max(proxy.size.width - 16, 1))
                            let documentPoint = CGPoint(x:value.location.x * CGFloat(scale),y:value.location.y * CGFloat(Double(project.height) / Double(max(proxy.size.height - 16, 1))))
                            activeStroke = Stroke(points: [documentPoint], color: erase ? .white : color, width: CGFloat(erase ? brushSize * 2.4 * scale : brushSize * scale), erased: erase, opacity: opacity / 100)
                        } else {
                            let scaleX = CGFloat(project.width) / max(proxy.size.width - 16, 1)
                            let scaleY = CGFloat(project.height) / max(proxy.size.height - 16, 1)
                            activeStroke?.points.append(CGPoint(x:value.location.x * scaleX,y:value.location.y * scaleY))
                        }
                    }
                    .onEnded { _ in
                        if let activeStroke { strokes.append(activeStroke) }
                        activeStroke = nil
                    })
                if strokes.isEmpty && activeStroke == nil {
                    VStack(spacing: 8) {
                        Image(systemName: "scribble.variable").font(.system(size: 36, weight: .ultraLight))
                        Text("Your canvas").font(.headline)
                        Text("Draw with touch or Apple Pencil").font(.caption)
                    }.foregroundStyle(.black.opacity(0.25)).allowsHitTesting(false)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.black.opacity(0.12)))
            .padding(8)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .background(DBTheme.panel, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(DBTheme.line))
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

    private func clear() {
        guard !strokes.isEmpty else { return }
        undoStack.append(strokes)
        redoStack.removeAll()
        strokes.removeAll()
    }

    private func exportImage(format: String) {
        let renderer = ImageRenderer(content:
            ZStack {
                Color.white
                if let image = project.preview {
                    Image(uiImage:image).resizable().frame(width:CGFloat(project.width),height:CGFloat(project.height))
                }
                Canvas { context, _ in
                    for stroke in backgroundStrokes + strokes {
                        context.blendMode = stroke.erased ? .clear : .normal
                        context.stroke(stroke.path, with: .color(stroke.color.opacity(stroke.opacity)), style: StrokeStyle(lineWidth: stroke.width, lineCap: .round, lineJoin: .round))
                        context.blendMode = .normal
                    }
                }
            }
            .frame(width: CGFloat(project.width), height: CGFloat(project.height))
        )
        renderer.scale = 1
        guard let image = renderer.uiImage else { return }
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

private struct LayersSheet: View {
    let projectID: UUID
    let width: Int
    let height: Int
    let onSelect: (UUID) -> Void
    let onAdd: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var document: CanvasDocument?
    @State private var renameTarget: UUID?
    @State private var renameText = ""

    private func reload() { document = CanvasStore.loadDocument(projectID,width:width,height:height) }

    var body: some View {
        NavigationStack {
            List {
                if let document {
                    Section {
                        ForEach(document.layers.reversed()) { layer in
                            HStack(spacing:10) {
                                Button { CanvasStore.setLayerVisibility(projectID,layerID:layer.id,visible:!layer.isVisible); reload() } label: {
                                    Image(systemName:layer.isVisible ? "eye" : "eye.slash")
                                        .foregroundStyle(layer.isVisible ? DBTheme.ice : .secondary)
                                        .frame(width:28)
                                }.buttonStyle(.plain)
                                Button { onSelect(layer.id); dismiss() } label: {
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(layer.name).font(.body.weight(document.selectedLayerID == layer.id ? .semibold : .regular))
                                        Text("\(layer.strokes.count) strokes · \(Int(layer.opacity*100))%").font(.caption).foregroundStyle(.secondary)
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                }.buttonStyle(.plain)
                                if document.selectedLayerID == layer.id { Image(systemName:"checkmark.circle.fill").foregroundStyle(DBTheme.blue) }
                            }
                            .contextMenu {
                                Button("Rename") { renameTarget=layer.id; renameText=layer.name }
                                Button("Delete",role:.destructive) { CanvasStore.removeLayer(projectID,layerID:layer.id); reload() }
                                    .disabled(document.layers.count <= 1)
                            }
                        }
                    } header: {
                        Text("\(document.layers.count) / \(document.maximumLayers) layers")
                    } footer: {
                        Text("The layer limit is estimated from canvas resolution and a conservative memory budget. Larger canvases allow fewer layers.")
                    }
                }
            }
            .navigationTitle("Layers")
            .toolbar {
                ToolbarItem(placement:.topBarLeading) { Button("Done") { dismiss() } }
                ToolbarItem(placement:.topBarTrailing) {
                    Button { onAdd(); reload() } label: { Image(systemName:"plus") }
                        .disabled((document?.layers.count ?? 0) >= (document?.maximumLayers ?? 1))
                }
            }
            .onAppear(perform:reload)
            .alert("Rename layer",isPresented:Binding(get:{renameTarget != nil},set:{if !$0 {renameTarget=nil}})) {
                TextField("Layer name",text:$renameText)
                Button("Cancel",role:.cancel){renameTarget=nil}
                Button("Save"){
                    if let id=renameTarget { CanvasStore.renameLayer(projectID,layerID:id,name:renameText) }
                    renameTarget=nil; reload()
                }
            }
        }
        .presentationDetents([.medium,.large])
    }
}

private struct SharePayload: Identifiable {
    let id = UUID()
    let data: Data
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
