import SwiftUI
import PhotosUI
import VisionKit

/// Add food: describe it, photograph it (or a label), scan a barcode, pick from
/// recent foods or favourites, or quick-add numbers. Items collect in a basket
/// whose amounts can be edited, then all go to the diary at once.
struct AddFoodView: View {
    @State private var day: Date
    @State var meal: String
    var onSaved: () -> Void
    /// Set when choosing ingredients for a recipe: items are handed back instead of logged.
    var onPick: (([FoodItem]) -> Void)?

    init(iso: String, meal: String, mode: Mode = .describe, onSaved: @escaping () -> Void) {
        _day = State(initialValue: Parse.isoDate(iso) ?? Date())
        _meal = State(initialValue: meal)
        _mode = State(initialValue: mode)
        self.onSaved = onSaved
    }

    /// Choose ingredients (by describing, photo, barcode, recent, favourites or numbers) for a recipe.
    init(pickIngredients onPick: @escaping ([FoodItem]) -> Void) {
        _day = State(initialValue: Date())
        _meal = State(initialValue: "Dinner")
        self.onSaved = {}
        self.onPick = onPick
    }

    private var iso: String { Parse.isoString(day) }
    private var isToday: Bool { iso == Parse.isoString(Date()) }

    enum Mode: String, CaseIterable { case describe = "Describe", search = "Search", photo = "Photo", barcode = "Barcode", recent = "Recent", favourites = "Favourites", drinks = "Drinks", quick = "Quick" }

    @Environment(\.dismiss) private var dismiss
    @State private var mode: Mode = .describe
    @State private var basket: [FoodItem] = []
    @State private var remember: Set<UUID> = []
    @State private var busy = false
    @State private var error: String?
    @State private var notes: String?
    /// The AI job behind the items on screen, if any.
    @State private var aiJob: String?

    // describe
    @State private var text = ""
    // photo
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    /// Basket items that came from the current photo, so "Try again" can replace them.
    @State private var photoItemIDs: [UUID] = []
    @State private var photoNote = ""
    @State private var photo: UIImage?
    // barcode
    @State private var showScanner = false
    @State private var code = ""
    // lists
    @State private var recent: [FoodItem] = []
    @State private var searchText = ""
    @State private var searchResults: [FoodItem] = []
    @State private var searched = false
    @State private var favourites: [FoodItem] = []
    // quick
    @State private var qName = ""
    @State private var qCals = ""
    @State private var qPro = ""
    @State private var qFib = ""

    var body: some View {
        NavigationStack {
            Form {
                if onPick == nil {
                Section {
                    DatePicker("Day", selection: $day, in: ...Date(), displayedComponents: .date)
                    if !isToday {
                        Label("Not today: this will go in \(day.formatted(.dateTime.weekday(.wide).day().month(.wide))).",
                              systemImage: "exclamationmark.triangle")
                            .foregroundStyle(Color.fibre).font(.callout)
                    }
                    Picker("Meal", selection: $meal) { ForEach(FoodRules.meals, id: \.self) { Text($0) } }
                    Picker("Add by", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) } }
                        .pickerStyle(.menu)
                }
                } else {
                    Section {
                        Picker("Add by", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) } }
                            .pickerStyle(.menu)
                    } footer: {
                        Text("Enter amounts for the whole recipe, for example \"500g chicken breast, 2 onions, 400g chopped tomatoes\".")
                    }
                }

                if mode == .describe && !recent.isEmpty {
                    Section {
                        ForEach(recent.prefix(6)) { it in
                            Button { add([it]) } label: {
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(it.name).foregroundStyle(.primary)
                                        Text(amountText(it)).font(.caption).foregroundStyle(Color.brandMuted)
                                    }
                                    Spacer()
                                    Text("\(Int(it.cals)) kcal")
                                        .font(.system(.subheadline, design: .rounded).weight(.medium))
                                        .foregroundStyle(Color.brandMuted)
                                    Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
                                }
                            }
                        }
                        Button("More recent foods…") { mode = .recent }.font(.callout)
                    } header: { Text("Recent: tap to add") }
                }

                switch mode {
                case .describe: describeSection
                case .photo: photoSection
                case .barcode: barcodeSection
                case .recent: listSection(recent, empty: "Loading recent foods…", load: loadRecent)
                case .favourites: listSection(favourites, empty: "No favourites yet.", load: loadFavourites)
                case .quick: quickSection
                case .search: searchSection
                case .drinks: drinksSections
                }

                if busy { Section { HStack { ProgressView(); Text("Working…") } } }
                if let error { Section { Text(error).foregroundStyle(Color.over) } }
                if let aiJob, !busy, AIStatus.shared.lastEngine[aiJob] != nil { Section { AIEngineNote(job: aiJob) } }
                if let notes, !notes.isEmpty { Section { Text(notes).font(.caption).foregroundStyle(Color.brandMuted) } }

                if !basket.isEmpty { basketSection }
            }
            .brandedList()
            .navigationTitle(onPick == nil ? "Add food" : "Add ingredients")
            .task { if recent.isEmpty { await loadRecent() } }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(onPick == nil ? "Save \(basket.count)" : "Add \(basket.count)") {
                        if let onPick { onPick(basket); dismiss() } else { save() }
                    }.disabled(basket.isEmpty || busy)
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { img in photo = img; analysePhoto(img) }.ignoresSafeArea()
            }
            .sheet(isPresented: $showScanner) {
                NavigationStack {
                    BarcodeScanner { value in
                        showScanner = false
                        code = value
                        lookup(value)
                    }
                    .ignoresSafeArea()
                    .navigationTitle("Scan a barcode")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showScanner = false } } }
                }
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                        photo = img
                        analysePhoto(img)
                    }
                }
            }
        }
    }

    // MARK: Sections

    private var describeSection: some View {
        Section {
            TextField("e.g. 2 slices wheaten bread with butter and a coffee with milk", text: $text, axis: .vertical)
                .lineLimit(3...6)
            Button("Work it out") { analyseText() }.disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || busy)
        } footer: {
            Text("AI estimates each item for a Northern Ireland portion, using your remembered foods where they match.")
        }
    }

    private var photoSection: some View {
        Section {
            Button { showCamera = true } label: { Label("Take a photo", systemImage: "camera") }
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label("Choose from photos", systemImage: "photo.on.rectangle")
            }
            if let photo {
                Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            TextField(photo == nil ? "Optional note, e.g. turkey mince 5% fat, half the plate"
                                   : "Not right? Tell the AI, e.g. it's turkey mince, 5% fat",
                      text: $photoNote, axis: .vertical)
                .lineLimit(1...3)
            if let photo {
                Button {
                    analysePhoto(photo, replacing: true)
                } label: {
                    Label(photoItemIDs.isEmpty ? "Read this photo" : "Try again with my note", systemImage: "arrow.clockwise")
                }
                .disabled(busy || (!photoItemIDs.isEmpty && photoNote.trimmingCharacters(in: .whitespaces).isEmpty))
            }
        } footer: {
            Text(photo == nil
                 ? "A meal, or a nutrition label to read the values exactly. A note helps: what it is, the brand, the fat percentage, or how much you ate."
                 : "Your note is treated as correct, so name the food, type or amount. Trying again replaces what this photo added to the list.")
        }
    }

    private var barcodeSection: some View {
        Section {
            if DataScannerViewController.isSupported {
                Button { showScanner = true } label: { Label("Scan with camera", systemImage: "barcode.viewfinder") }
            }
            HStack {
                TextField("Or type the barcode number", text: $code).keyboardType(.numberPad)
                Button("Look up") { lookup(code) }.disabled(code.count < 6 || busy)
            }
        } footer: {
            Text("Looked up on Open Food Facts.")
        }
    }

    private func listSection(_ items: [FoodItem], empty: String, load: @escaping () async -> Void) -> some View {
        Section {
            if items.isEmpty { Text(empty).foregroundStyle(Color.brandMuted) }
            ForEach(items) { it in
                Button { add([it]) } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(it.name).foregroundStyle(.primary)
                            Text(amountText(it)).font(.caption).foregroundStyle(Color.brandMuted)
                        }
                        Spacer()
                        Text("\(Int(it.cals)) kcal")
                            .font(.system(.subheadline, design: .rounded).weight(.medium))
                            .foregroundStyle(Color.brandMuted)
                        Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
                    }
                }
            }
        }
        .task { if items.isEmpty { await load() } }
    }

    private var searchSection: some View {
        Section {
            HStack {
                TextField("e.g. Warburtons crumpet", text: $searchText)
                    .submitLabel(.search)
                    .onSubmit { searchFoods() }
                Button("Search") { searchFoods() }.disabled(searchText.count < 2 || busy)
            }
            if searched && searchResults.isEmpty && !busy { Text("Nothing found. Try fewer words, or the brand name.").foregroundStyle(Color.brandMuted) }
            ForEach(searchResults) { it in
                Button { add([it]) } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(it.name).foregroundStyle(.primary)
                            Text("\(amountText(it)) · \(Int(it.per.cals)) kcal per 100 g").font(.caption).foregroundStyle(Color.brandMuted)
                        }
                        Spacer()
                        DensityChip(cals: it.per.cals, pro: it.per.pro, fib: it.per.fib)
                        Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
                    }
                }
            }
        } footer: {
            Text("Searches UK products on Open Food Facts. Check the amount in the list below before saving.")
        }
    }

    @ViewBuilder private var drinksSections: some View {
        Section {
            ForEach(Drinks.alcohol) { d in drinkRow(d) }
        } header: { Text("Alcohol") } footer: {
            Text("The UK guideline is no more than 14 units a week. Units this week show on Today.")
        }
        Section("Other drinks") {
            ForEach(Drinks.other) { d in drinkRow(d) }
        }
    }

    private func drinkRow(_ d: Drinks.Drink) -> some View {
        Button { add([.quick(name: d.logName, cals: d.cals, pro: 0, fib: 0)]) } label: {
            HStack {
                Text(d.name).foregroundStyle(.primary)
                Spacer()
                if let u = d.units { Text(String(format: "%.1f u", u)).font(.caption).foregroundStyle(Color.brandMuted) }
                Text("\(Int(d.cals)) kcal").foregroundStyle(Color.brandMuted)
                Image(systemName: "plus.circle.fill").foregroundStyle(.tint)
            }
        }
    }

    private func searchFoods() {
        run {
            searchResults = try await API.call("searchFoods", [searchText], as: [FoodItem].self)
            searched = true
        }
    }

    private var quickSection: some View {
        Section {
            TextField("Name", text: $qName)
            TextField("Calories", text: $qCals).keyboardType(.numberPad)
            TextField("Protein (g)", text: $qPro).keyboardType(.decimalPad)
            TextField("Fibre (g)", text: $qFib).keyboardType(.decimalPad)
            Button("Add") {
                add([.quick(name: qName.isEmpty ? "Quick add" : qName, cals: Parse.number(qCals) ?? 0,
                            pro: Parse.number(qPro) ?? 0, fib: Parse.number(qFib) ?? 0)])
                qName = ""; qCals = ""; qPro = ""; qFib = ""
            }
            .disabled(Parse.number(qCals) == nil)
        }
    }

    private var basketSection: some View {
        Section {
            ForEach($basket) { $it in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField("Name", text: $it.name).font(.system(.headline, design: .rounded))
                        if it.confidence == "low" { Image(systemName: "questionmark.circle").foregroundStyle(Color.fibre) }
                    }
                    HStack {
                        TextField("Amount", value: $it.qty, format: .number).keyboardType(.decimalPad)
                            .frame(width: 70).textFieldStyle(.roundedBorder)
                        Text(it.unit == "g" ? "g" : "portion")
                        Spacer()
                        Text("\(Int(it.cals)) kcal · \(String(format: "%.0f", it.pro)) g P · \(String(format: "%.1f", it.fib)) g F")
                            .font(.caption).monospacedDigit()
                    }
                    Toggle("Remember this", isOn: Binding(
                        get: { remember.contains(it.id) },
                        set: { if $0 { remember.insert(it.id) } else { remember.remove(it.id) } }))
                        .font(.caption)
                }
                .swipeActions {
                    Button("Favourite") { favourite(it) }.tint(.fibre)
                }
            }
            .onDelete { basket.remove(atOffsets: $0) }
        } header: {
            HStack {
                Text("To add")
                Spacer()
                Text("\(Int(basket.reduce(0) { $0 + $1.cals })) kcal")
            }
        } footer: {
            Text("Change an amount and the nutrition rescales. Swipe left to remove or favourite.")
        }
    }

    // MARK: Actions

    private func add(_ items: [FoodItem]) {
        basket.append(contentsOf: items.map { var c = $0; c.id = UUID(); return c })
    }

    private func analyseText() {
        run {
            let r = try await API.call("analyzeFoodText", [text], as: FoodResult.self)
            add(r.items)
            aiJob = "analyzeFoodText"
            notes = r.notes
            if r.items.isEmpty { error = "Nothing recognised. Try describing it differently." }
        }
    }

    private func analysePhoto(_ img: UIImage, replacing: Bool = false) {
        guard let jpeg = img.resizedJPEG(maxSide: 1280) else { return }
        if replacing {
            basket.removeAll { photoItemIDs.contains($0.id) }
        }
        photoItemIDs = []
        run {
            let r = try await API.call("analyzeFoodImage",
                                       ["data:image/jpeg;base64," + jpeg.base64EncodedString(), "image/jpeg", photoNote],
                                       as: FoodResult.self)
            let fresh = r.items.map { var c = $0; c.id = UUID(); return c }
            basket.append(contentsOf: fresh)
            photoItemIDs = fresh.map(\.id)
            aiJob = "analyzeFoodImage"
            notes = r.notes
            if r.items.isEmpty { error = r.notes ?? "Couldn't find any food in that photo." }
        }
    }

    private func lookup(_ value: String) {
        run {
            let r = try await API.call("lookupBarcode", [value], as: BarcodeResult.self)
            if r.found, let items = r.items {
                add(items)
                notes = (r.servingLabel.map { "Serving: \($0)." } ?? "") + ((r.fiberMissing ?? false) ? " Fibre isn't listed for this product." : "")
            } else {
                error = "That barcode isn't on Open Food Facts\((r.incomplete ?? false) ? " with nutrition values" : ""). Try a photo of the label instead."
            }
        }
    }

    private func loadRecent() async {
        if let r = try? await API.call("getRecentFoods", as: [FoodItem].self) { recent = r }
    }

    private func loadFavourites() async {
        if let r = try? await API.call("getFavorites", as: [FoodItem].self) { favourites = r }
    }

    private func favourite(_ it: FoodItem) {
        run {
            try await API.run("addFavorite", [it.asDict])
            notes = "\(it.name) added to favourites."
            favourites = []
        }
    }

    private func save() {
        // As in the web app: changing a Gemini estimate's amount by more than 10% counts
        // as a correction, so it's remembered for next time.
        let items = basket.map { it -> [String: Any] in
            let corrected = it.source == "gemini" && (it.origQty ?? 0) > 0 && abs(it.qty - it.origQty!) / it.origQty! > 0.1
            return it.saveDict(remember: remember.contains(it.id) || corrected)
        }
        run {
            try await API.run("saveFoodItems", [items, iso, meal])
            onSaved()
            dismiss()
        }
    }

    private func run(_ work: @escaping () async throws -> Void) {
        aiJob = nil
        busy = true
        error = nil
        Task {
            do { try await work() } catch { self.error = error.localizedDescription }
            busy = false
        }
    }

    private func amountText(_ it: FoodItem) -> String {
        it.unit == "g" ? "\(Int(it.qty)) g" : (it.qty == 1 ? "1 portion" : "\(it.qty) portions")
    }
}

// MARK: - Camera, barcode scanner, image helper

struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onImage(img) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

struct BarcodeScanner: UIViewControllerRepresentable {
    var onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.ean13, .ean8, .upce, .code128, .code39])],
            qualityLevel: .balanced, recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        DispatchQueue.main.async { try? vc.startScanning() }
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onCode) }

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        var done = false
        init(_ onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard !done else { return }
            for item in addedItems {
                if case .barcode(let b) = item, let v = b.payloadStringValue {
                    done = true
                    dataScanner.stopScanning()
                    onCode(v)
                    return
                }
            }
        }
    }
}

extension UIImage {
    func resizedJPEG(maxSide: CGFloat, quality: CGFloat = 0.7) -> Data? {
        let longest = max(size.width, size.height)
        let scale = longest > maxSide ? maxSide / longest : 1
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let img = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: target))
        }
        return img.jpegData(compressionQuality: quality)
    }
}
