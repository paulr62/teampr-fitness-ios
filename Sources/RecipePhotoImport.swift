import SwiftUI
import PhotosUI

/// Reads a recipe from photos (a cookbook page, a screenshot, a handwritten card) with Gemini,
/// then opens the recipe builder with the ingredients filled in to check and save.
struct RecipePhotoImportView: View {
    var onSaved: () -> Void

    @State private var photos: [UIImage] = []
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showCamera = false
    @State private var name = ""
    @State private var busy = false
    @State private var progress = ""
    @State private var error: String?
    @State private var result: Draft?

    struct Draft: Identifiable {
        let id = UUID()
        var name: String
        var items: [FoodItem]
        var servings: Double
    }

    /// Kept under Code.gs's 300-character limit for a photo note.
    private let note = "Photo of a recipe (book, screenshot or handwritten). List EVERY ingredient with its amount for the WHOLE recipe as written; convert cups/spoons to grams. Ignore the method. Start notes with 'Serves N' if it says how many it serves, and the recipe title."

    var body: some View {
        Form {
            Section {
                PhotosPicker(selection: $pickerItems, maxSelectionCount: 4, matching: .images) {
                    Label("Choose photos or screenshots", systemImage: "photo.on.rectangle")
                }
                Button { showCamera = true } label: { Label("Take a photo", systemImage: "camera") }
            } footer: {
                Text("A cookbook or magazine page, a screenshot, or a handwritten card. If the ingredients run over two pages, add a photo of each (up to 4). Only the ingredients list matters; the method is ignored.")
            }

            if !photos.isEmpty {
                Section {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(photos.indices, id: \.self) { i in
                                Image(uiImage: photos[i]).resizable().scaledToFill()
                                    .frame(width: 90, height: 120).clipShape(RoundedRectangle(cornerRadius: 8))
                                    .overlay(alignment: .topTrailing) {
                                        Button { photos.remove(at: i) } label: {
                                            Image(systemName: "xmark.circle.fill").foregroundStyle(.white, .black.opacity(0.6))
                                        }.padding(4)
                                    }
                            }
                        }
                    }
                    TextField("Recipe name (optional)", text: $name)
                    Button(busy ? "Reading… \(progress)" : "Read the recipe") { read() }
                        .bold().disabled(busy)
                }
            }

            if let error { Section { Text(error).foregroundStyle(.red) } }

            Section {
                Text("Uses your Gemini key: one AI request per photo. Check the amounts before saving: handwriting and fractions are sometimes misread.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Recipe from a photo")
        .onChange(of: pickerItems) { _, items in
            Task {
                for it in items {
                    if let d = try? await it.loadTransferable(type: Data.self), let img = UIImage(data: d), photos.count < 4 {
                        photos.append(img)
                    }
                }
                pickerItems = []
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { img in if photos.count < 4 { photos.append(img) } }.ignoresSafeArea()
        }
        .sheet(item: $result) { d in
            RecipeEditorView(startName: d.name, startItems: d.items, startServings: d.servings) {
                onSaved()
                photos = []; name = ""
            }
        }
    }

    private func read() {
        busy = true
        error = nil
        Task {
            var items: [FoodItem] = []
            var notes: [String] = []
            do {
                for (i, img) in photos.enumerated() {
                    progress = photos.count > 1 ? "\(i + 1) of \(photos.count)" : ""
                    // Larger than food photos so small print stays readable.
                    guard let jpeg = img.resizedJPEG(maxSide: 2000, quality: 0.8) else { continue }
                    let r = try await API.call("analyzeFoodImage",
                                               ["data:image/jpeg;base64," + jpeg.base64EncodedString(), "image/jpeg", note],
                                               as: FoodResult.self)
                    items += r.items
                    if let n = r.notes { notes.append(n) }
                }
                if items.isEmpty {
                    error = "No ingredients found. Try a sharper photo of the ingredients list, in good light."
                } else {
                    let all = notes.joined(separator: " ")
                    result = Draft(name: name.isEmpty ? title(from: all) : name,
                                   items: items.map { var c = $0; c.id = UUID(); c.source = "recipe"; return c },
                                   servings: servings(from: all))
                }
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
            progress = ""
        }
    }

    /// "Serves 4", "Serves 4-6", "Makes 8 portions" → 4 / 4 / 8.
    private func servings(from text: String) -> Double {
        let pattern = #"(?i)(?:serves|makes|servings?|portions?)\s*:?\s*(\d+)"#
        if let m = text.firstMatch(pattern), m.count > 1, let n = Double(m[1]), n >= 1, n <= 24 { return n }
        return 1
    }

    private func title(from text: String) -> String {
        // Gemini usually writes "Serves 4. Chicken curry." – take the part that isn't the serving count.
        let parts = text.components(separatedBy: CharacterSet(charactersIn: ".\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.range(of: #"(?i)^(serves|makes|servings?|portions?)\b"#, options: .regularExpression) == nil }
        if let t = parts.first, t.count <= 60 { return t.replacingOccurrences(of: #"(?i)^(title|recipe)\s*:\s*"#, with: "", options: .regularExpression) }
        return "Recipe from a photo"
    }
}
