import SwiftUI

/// A PDF summary for a GP or prescriber, and a CSV of every day for a spreadsheet.
struct ReportsView: View {
    @State private var weeks = 12
    @State private var includeMedication = false
    @State private var pdf: URL?
    @State private var csv: URL?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Picker("Period", selection: $weeks) {
                    Text("4 weeks").tag(4); Text("12 weeks").tag(12); Text("6 months").tag(26); Text("1 year").tag(52)
                }
                if AppPrefs.showMounjaro {
                    Toggle("Include medication doses", isOn: $includeMedication)
                }
                Button { makePDF() } label: {
                    HStack { Label("Create PDF report", systemImage: "doc.richtext"); if busy { Spacer(); ProgressView() } }
                }
                .disabled(busy)
                if let pdf {
                    ShareLink(item: pdf) { Label("Share or save the PDF", systemImage: "square.and.arrow.up") }
                }
            } header: {
                Text("Report for your GP")
            } footer: {
                Text("Weight trend and BMI, then weekly averages of calories, protein, fibre, steps and sleep. Medication is left out unless you switch it on. Send it by email, print it, or save it to Files.")
            }

            Section {
                Button { makeCSV() } label: { Label("Export all data (CSV)", systemImage: "tablecells") }
                    .disabled(busy)
                if let csv {
                    ShareLink(item: csv) { Label("Share or save the CSV", systemImage: "square.and.arrow.up") }
                }
            } footer: {
                Text("One row per day: weight, trend, calories, protein, fibre, steps, active energy, sleep and water. Opens in Excel, Numbers or Google Sheets.")
            }

            if let error { Section { Text(error).foregroundStyle(.red) } }
        }
        .navigationTitle("Reports and export")
        .onChange(of: weeks) { _, _ in pdf = nil }
        .onChange(of: includeMedication) { _, _ in pdf = nil }
    }

    private func makePDF() {
        struct Report: Decodable { let url: String; let name: String }
        busy = true; error = nil
        Task {
            defer { busy = false }
            do {
                let r = try await API.call("createProgressReport", [weeks, includeMedication], as: Report.self)
                pdf = URL(string: r.url)
            } catch { self.error = error.localizedDescription }
        }
    }

    private func makeCSV() {
        busy = true; error = nil
        Task {
            defer { busy = false }
            do {
                let text = try await API.call("exportCsv", [3650], as: String.self)
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("PR Fitness data \(Parse.isoString(Date())).csv")
                try text.write(to: url, atomically: true, encoding: .utf8)
                csv = url
            } catch { self.error = error.localizedDescription }
        }
    }
}
