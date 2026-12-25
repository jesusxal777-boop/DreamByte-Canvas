import Foundation
import CoreGraphics

/// Persistent, self-contained document model used by the .cnvs format.
struct CanvasDocument: Codable, Identifiable {
    var id: UUID
    var name: String
    var width: Int
    var height: Int
    var createdAt: Date
    var modifiedAt: Date
    var backgroundRGBA: [Double]
    var importedImagePNG: Data?
    var layers: [CanvasLayer]
    var selectedLayerID: UUID
    // Optional so older .cnvs documents still decode. Animation mode treats
    // each layer as one frame, in document order.
    var animationEnabled: Bool?
    var animationFPS: Double?
    var onionSkinEnabled: Bool?
    var onionSkinOpacity: Double?

    init(id: UUID = UUID(), name: String, width: Int, height: Int,
         backgroundRGBA: [Double] = [1, 1, 1, 1], importedImagePNG: Data? = nil) {
        let first = CanvasLayer(name: "Layer 1")
        self.id = id
        self.name = name
        self.width = max(1, width)
        self.height = max(1, height)
        self.createdAt = Date()
        self.modifiedAt = Date()
        self.backgroundRGBA = backgroundRGBA
        // The imported image is a real layer now, not a fixed background.
        self.importedImagePNG = nil
        if let importedImagePNG {
            let imageLayer = CanvasLayer(name: "Imported image", imagePNG: importedImagePNG)
            self.layers = [imageLayer, first]
        } else {
            self.layers = [first]
        }
        self.selectedLayerID = first.id
    }

    /// Moves a legacy fixed imported image into a real bottom layer.
    mutating func migrateImportedImage() {
        guard let importedImagePNG else { return }
        layers.insert(CanvasLayer(name: "Imported image", imagePNG: importedImagePNG), at: 0)
        self.importedImagePNG = nil
        modifiedAt = Date()
    }

    var maximumLayers: Int { CanvasLayerBudget.maximumLayers(width: width, height: height) }
    var visibleLayerCount: Int { layers.filter(\.isVisible).count }

    mutating func addLayer(name: String? = nil) -> Bool {
        guard layers.count < maximumLayers else { return false }
        let layer = CanvasLayer(name: name ?? "Layer \(layers.count + 1)")
        layers.append(layer)
        selectedLayerID = layer.id
        modifiedAt = Date()
        return true
    }

    mutating func removeLayer(_ id: UUID) {
        guard layers.count > 1, let index = layers.firstIndex(where: { $0.id == id }) else { return }
        layers.remove(at: index)
        if selectedLayerID == id { selectedLayerID = layers[min(index, layers.count - 1)].id }
        modifiedAt = Date()
    }

    mutating func moveLayer(from source: Int, to destination: Int) {
        guard layers.indices.contains(source), destination >= 0, destination < layers.count, source != destination else { return }
        let item = layers.remove(at: source)
        layers.insert(item, at: destination)
        modifiedAt = Date()
    }
}

struct CanvasLayer: Codable, Identifiable {
    var id: UUID
    var name: String
    var isVisible: Bool
    var opacity: Double
    var strokes: [CanvasDocumentStroke]
    // Optional so older .cnvs documents (without these keys) still decode.
    var isLocked: Bool?
    var alphaLock: Bool?
    var clippingMask: Bool?
    /// Optional so older .cnvs documents still decode. When present, this
    /// layer carries a full-canvas image under its strokes.
    var imagePNG: Data?
    /// Blend mode raw value (see LayerBlendMode in the app); nil = Normal.
    /// Optional so older .cnvs documents still decode.
    var blendMode: String?

    var locked: Bool { isLocked ?? false }
    var alphaLocked: Bool { alphaLock ?? false }
    var isClippingMask: Bool { clippingMask ?? false }

    init(id: UUID = UUID(), name: String, isVisible: Bool = true, opacity: Double = 1, strokes: [CanvasDocumentStroke] = [],
         isLocked: Bool? = nil, alphaLock: Bool? = nil, clippingMask: Bool? = nil, imagePNG: Data? = nil,
         blendMode: String? = nil) {
        self.id = id
        self.name = name
        self.isVisible = isVisible
        self.opacity = min(1, max(0, opacity))
        self.strokes = strokes
        self.isLocked = isLocked
        self.alphaLock = alphaLock
        self.clippingMask = clippingMask
        self.imagePNG = imagePNG
        self.blendMode = blendMode
    }
}

/// Coordinates are normalized to the document, never to the screen size.
struct CanvasDocumentStroke: Codable, Identifiable {
    var id: UUID
    var points: [CanvasDocumentPoint]
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double
    var width: Double
    var opacity: Double
    var brush: String
    var isEraser: Bool
    // Optional so older .cnvs documents still decode. True for ColorDrop fills.
    var isFilled: Bool?

    init(id: UUID = UUID(), points: [CanvasDocumentPoint], red: Double, green: Double, blue: Double,
         alpha: Double = 1, width: Double, opacity: Double = 1, brush: String = "pencil", isEraser: Bool = false,
         isFilled: Bool? = nil) {
        self.id = id
        self.points = points
        self.red = red; self.green = green; self.blue = blue; self.alpha = alpha
        self.width = width; self.opacity = opacity; self.brush = brush; self.isEraser = isEraser
        self.isFilled = isFilled
    }
}

struct CanvasDocumentPoint: Codable {
    var x: Double
    var y: Double
    init(x: Double, y: Double) { self.x = x; self.y = y }
}

/// Conservative memory estimate: one RGBA surface per layer, with headroom for
/// temporary compositing/undo buffers. This is a policy limit, not a device benchmark.
enum CanvasLayerBudget {
    static let workingMemoryBudget = 192 * 1024 * 1024
    static let buffersPerLayer = 2.5
    static let absoluteMaximum = 32

    static func maximumLayers(width: Int, height: Int) -> Int {
        let w = max(1, width), h = max(1, height)
        let (pixels, overflow) = w.multipliedReportingOverflow(by: h)
        guard !overflow else { return 1 }
        let (bytes, byteOverflow) = pixels.multipliedReportingOverflow(by: 4)
        guard !byteOverflow, bytes > 0 else { return 1 }
        let estimatedCost = Double(bytes) * buffersPerLayer
        return max(1, min(absoluteMaximum, Int(Double(workingMemoryBudget) / estimatedCost)))
    }
}

enum CanvasDocumentStore {
    static let fileExtension = "cnvs"

    static var directory: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent("DreamByteCanvas", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func url(for id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension(fileExtension)
    }

    static func save(_ document: inout CanvasDocument) throws {
        document.modifiedAt = Date()
        let data = try encode(document)
        try data.write(to: url(for: document.id), options: .atomic)
    }

    static func encode(_ document: CanvasDocument) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(document)
    }

    static func decode(_ data: Data) throws -> CanvasDocument {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var document = try decoder.decode(CanvasDocument.self, from: data)
        document.migrateImportedImage()
        return document
    }

    static func load(id: UUID) throws -> CanvasDocument {
        let data = try Data(contentsOf: url(for: id))
        return try decode(data)
    }

    static func duplicate(_ sourceID: UUID, newID: UUID, newName: String) throws {
        var copy = try load(id: sourceID)
        copy.id = newID
        copy.name = newName
        copy.createdAt = Date()
        copy.modifiedAt = Date()
        try save(&copy)
    }

    static func delete(id: UUID) throws {
        let file = url(for: id)
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.removeItem(at: file)
        }
    }

    static func rename(id: UUID, to name: String) throws {
        var document = try load(id: id)
        document.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !document.name.isEmpty else { return }
        try save(&document)
    }
}

/// Gallery grouping is independent of document contents; each project can belong to one stack.
struct CanvasStack: Codable, Identifiable {
    var id: UUID
    var name: String
    var projectIDs: [UUID]
    var createdAt: Date
    init(id: UUID = UUID(), name: String, projectIDs: [UUID]) {
        self.id = id; self.name = name; self.projectIDs = projectIDs; self.createdAt = Date()
    }
}
