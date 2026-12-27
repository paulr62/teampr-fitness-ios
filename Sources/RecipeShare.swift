import SwiftUI
import SwiftData
import UniformTypeIdentifiers

extension UTType {
    static let prRecipe = UTType(exportedAs: "uk.teampr.fitness.recipe")
}

/// A recipe as a small file you can send by Messages, AirDrop or email.
/// Opening it on another phone with the app shows it ready to save.
struct SharedRecipe: Codable {
    var app = "PR Weight and Fitness"
    var name: String
    var servings: Double
    var items: [FoodItem]

    /// Writes the recipe to a temporary .prrecipe file for sharing.
    func fileURL() throws -> URL {
        let safe = name.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent((safe.isEmpty ? "Recipe" : safe) + ".prrecipe")
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        return url
    }

    static func read(_ url: URL) throws -> SharedRecipe {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        // A recipe is a few kilobytes; refuse anything large before reading it.
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= 1_000_000 else { throw APIError.unreadable("That file is too large to be a recipe.") }
        let r = try JSONDecoder().decode(SharedRecipe.self, from: Data(contentsOf: url))
        guard !r.items.isEmpty else { throw APIError.unreadable("That recipe file has no ingredients.") }
        return r
    }
}

/// A share button for a saved recipe.
struct RecipeShareButton: View {
    let recipe: Recipe
    @State private var url: URL?

    var body: some View {
        Group {
            if let url {
                ShareLink(item: url, preview: SharePreview(recipe.name)) {
                    Label("Send to someone", systemImage: "square.and.arrow.up")
                }
            }
        }
        .task {
            url = try? SharedRecipe(name: recipe.name, servings: recipe.servings, items: recipe.items).fileURL()
        }
    }
}

/// Wraps an incoming recipe so it can drive a sheet.
struct IncomingRecipe: Identifiable {
    let id = UUID()
    let recipe: SharedRecipe
}

/// Backups that include the body fat calibration pairs and height as well as the data.
enum FullBackup {
    @MainActor
    static func export() async throws -> Data {
        let base = try await LocalBackend.shared.exportStore()
        guard var obj = try JSONSerialization.jsonObject(with: base) as? [String: Any] else { return base }
        let ctx = AppData.container.mainContext
        let pairs = (try? ctx.fetch(FetchDescriptor<CalibrationPair>())) ?? []
        obj["calibration"] = pairs.map {
            ["iso": $0.iso, "lbs": $0.lbs, "impedance": $0.impedance, "bodyFat": $0.bodyFat,
             "included": $0.included, "note": $0.note] as [String: Any]
        }
        if let h = UserDefaults.standard.object(forKey: "heightCm") as? Double { obj["heightCm"] = h }
        return try JSONSerialization.data(withJSONObject: obj)
    }

    @MainActor
    static func restore(_ data: Data) async throws {
        guard var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            try await LocalBackend.shared.replaceStore(data)   // gives the usual "not a backup" message
            return
        }
        let cal = obj.removeValue(forKey: "calibration") as? [[String: Any]]
        let height = obj.removeValue(forKey: "heightCm") as? Double
        try await LocalBackend.shared.replaceStore(try JSONSerialization.data(withJSONObject: obj))
        if let height { UserDefaults.standard.set(height, forKey: "heightCm") }
        guard let cal else { return }
        let ctx = AppData.container.mainContext
        (try? ctx.fetch(FetchDescriptor<CalibrationPair>()))?.forEach { ctx.delete($0) }
        for c in cal {
            guard let iso = c["iso"] as? String, let lbs = c["lbs"] as? Double,
                  let z = c["impedance"] as? Double, let bf = c["bodyFat"] as? Double else { continue }
            let p = CalibrationPair(iso: iso, lbs: lbs, impedance: z, bodyFat: bf, note: c["note"] as? String ?? "")
            p.included = c["included"] as? Bool ?? true
            ctx.insert(p)
        }
        try? ctx.save()
    }
}
