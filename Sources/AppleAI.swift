import Foundation
import FoundationModels
import ImageIO
import SwiftUI
import UIKit

/// Which AI the phone-only mode uses.
enum AIMode: String, CaseIterable, Identifiable {
    case appleThenGemini = "apple_gemini", appleOnly = "apple", geminiOnly = "gemini"
    static let key = "aiMode"
    static var current: AIMode { AIMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .appleThenGemini }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .appleThenGemini: return "Apple, with Gemini as backup"
        case .appleOnly: return "Apple only"
        case .geminiOnly: return "Gemini only"
        }
    }
}

enum AIEngine: String, CaseIterable, Identifiable {
    case cloud, phone, gemini
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cloud: return "Apple private cloud"
        case .phone: return "Apple on this device"
        case .gemini: return "Google Gemini"
        }
    }
    var symbol: String {
        switch self {
        case .cloud: return "lock.icloud"
        case .phone: return "iphone"
        case .gemini: return "sparkles"
        }
    }
}

/// Which engine answered each kind of request last, so screens can say so.
@MainActor final class AIStatus: ObservableObject {
    static let shared = AIStatus()
    @Published private(set) var lastEngine: [String: AIEngine] = [:]
    func record(_ job: String, _ engine: String) { lastEngine[job] = AIEngine(rawValue: engine) }
}

/// "Answered by Apple private cloud", under an AI result. Empty for answers saved earlier.
struct AIEngineNote: View {
    let job: String
    @ObservedObject private var status = AIStatus.shared
    var body: some View {
        if let e = status.lastEngine[job] {
            Label("Answered by \(e.title)", systemImage: e.symbol)
                .font(.footnote).foregroundStyle(Color.brandMuted)
        }
    }
}

/// Apple's own models: the one on the device and the larger one on Private Cloud Compute.
/// Both need a device with Apple Intelligence turned on: iOS 26 for text on the device,
/// iOS 27 for photos and the private cloud.
enum AppleAI {
    /// Private Cloud Compute needs an entitlement Apple grants to the developer account. The build
    /// sets this together with the entitlement, so the app never tries it without permission.
    static var cloudApproved: Bool { (Bundle.main.object(forInfoDictionaryKey: "PRPrivateCloudCompute") as? Bool) ?? false }

    /// The private cloud and photo support come with Xcode 27. Older build machines leave them out.
    static var builtForCloud: Bool {
        #if compiler(>=6.4)
        return true
        #else
        return false
        #endif
    }

    /// Whether Apple's on-device model can look at photos in this build, on this version of iOS.
    static var phoneSeesPhotos: Bool {
        if #available(iOS 27.0, *) { return builtForCloud }
        return false
    }

    /// nil when ready, otherwise the reason in plain words.
    static func problem(_ engine: AIEngine) -> String? {
        if engine == .gemini { return Gemini.key.isEmpty ? "No key added" : nil }
        if engine == .cloud {
            guard builtForCloud else { return "Not in this version of the app yet" }
            guard cloudApproved else { return "Waiting for Apple's approval" }
            #if compiler(>=6.4)
            guard #available(iOS 27.0, *) else { return "Needs iOS 27" }
            let model = PrivateCloudComputeLanguageModel()
            switch model.availability {
            case .available: return model.quotaUsage.isLimitReached ? "Today's limit is used up" : nil
            case .unavailable(.deviceNotEligible): return "This device doesn't support it"
            case .unavailable: return "Not ready. Check Apple Intelligence is on"
            }
            #endif
        }
        guard #available(iOS 26.0, *) else { return "Needs iOS 26" }
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.deviceNotEligible): return "This device doesn't support it"
        case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in Settings"
        case .unavailable(.modelNotReady): return "Still downloading"
        case .unavailable: return "Not available"
        }
    }

    static func isReady(_ engine: AIEngine) -> Bool { problem(engine) == nil }

    // MARK: Called from the JavaScript host

    static func readyJSON() -> String {
        "{\"cloud\":\(isReady(.cloud)),\"phone\":\(isReady(.phone)),\"phonePhotos\":\(phoneSeesPhotos)}"
    }

    private final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String: String] = ["error": "It took too long to answer."]
        private var closed = false
        func set(_ v: [String: String]) { lock.lock(); if !closed { stored = v }; lock.unlock() }
        func close() -> [String: String] { lock.lock(); defer { lock.unlock() }; closed = true; return stored }
    }

    /// One request, done synchronously because Code.gs expects it to be. Only ever called on the
    /// JavaScript queue, never the main thread.
    static func generateSync(_ engine: String, _ requestJSON: String) -> String {
        func out(_ o: [String: String]) -> String {
            String(decoding: (try? JSONSerialization.data(withJSONObject: o)) ?? Data("{}".utf8), as: UTF8.self)
        }
        guard #available(iOS 26.0, *), let e = AIEngine(rawValue: engine), e != .gemini else { return out(["error": "Needs iOS 26."]) }
        if let p = problem(e) { return out(["error": p + "."]) }
        guard let req = (try? JSONSerialization.jsonObject(with: Data(requestJSON.utf8))) as? [String: Any] else {
            return out(["error": "The request couldn't be read."])
        }
        let request = Request(req)
        let box = Box(), sem = DispatchSemaphore(value: 0)
        let task = Task.detached(priority: .userInitiated) {
            do { box.set(["text": try await generate(e, request)]) }
            catch { box.set(["error": describe(error)]) }
            sem.signal()
        }
        if sem.wait(timeout: .now() + 75) == .timedOut { task.cancel() }
        return out(box.close())
    }

    // MARK: The request itself

    private struct Request: @unchecked Sendable {
        var system: String, prompt: String, image: Data?, temperature: Double, think: Bool, schema: [String: Any]?
        init(_ o: [String: Any]) {
            system = o["system"] as? String ?? ""
            prompt = o["prompt"] as? String ?? ""
            image = (o["image"] as? String).flatMap { $0.isEmpty ? nil : Data(base64Encoded: $0) }
            temperature = (o["temperature"] as? NSNumber)?.doubleValue ?? 0.3
            think = o["think"] as? Bool ?? false
            schema = o["schema"] as? [String: Any]
        }
    }

    @available(iOS 26.0, *)
    private static func generate(_ engine: AIEngine, _ r: Request) async throws -> String {
        let schema = try r.schema.map { try GenerationSchema(root: dynamic($0), dependencies: []) }
        let options = GenerationOptions(temperature: r.temperature)
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            let session: LanguageModelSession
            let context: ContextOptions
            if engine == .cloud {
                session = LanguageModelSession(model: PrivateCloudComputeLanguageModel()) { r.system }
                context = ContextOptions(reasoningLevel: r.think ? .moderate : .light)
            } else {
                // The on-device model has no reasoning levels.
                session = LanguageModelSession(model: SystemLanguageModel.default) { r.system }
                context = ContextOptions()
            }
            let image = try r.image.map(cgImage)
            let prompt = Prompt {
                r.prompt
                if let image { Attachment(image) }
            }
            if let schema {
                return try await session.respond(to: prompt, schema: schema, options: options, contextOptions: context).content.jsonString
            }
            return try await session.respond(to: prompt, options: options, contextOptions: context).content
        }
        #endif
        guard engine == .phone, r.image == nil else { throw APIError.server("Needs a newer version of this app or iOS.") }
        let session = LanguageModelSession(model: SystemLanguageModel.default) { r.system }
        if let schema {
            return try await session.respond(to: r.prompt, schema: schema, options: options).content.jsonString
        }
        return try await session.respond(to: r.prompt, options: options).content
    }

    /// Builds Apple's schema from the one AppleAI.js prepared.
    @available(iOS 26.0, *)
    private static func dynamic(_ s: [String: Any]) -> DynamicGenerationSchema {
        switch s["type"] as? String {
        case "object":
            let props = (s["props"] as? [[String: Any]] ?? []).map { p in
                DynamicGenerationSchema.Property(name: p["name"] as? String ?? "", description: nil,
                                                 schema: dynamic(p["schema"] as? [String: Any] ?? [:]),
                                                 isOptional: p["optional"] as? Bool ?? false)
            }
            return DynamicGenerationSchema(name: s["name"] as? String ?? "Answer", description: nil, properties: props)
        case "array": return DynamicGenerationSchema(arrayOf: dynamic(s["items"] as? [String: Any] ?? [:]))
        case "enum": return DynamicGenerationSchema(name: s["name"] as? String ?? "Choice", description: nil, anyOf: s["values"] as? [String] ?? [])
        case "number": return DynamicGenerationSchema(type: Double.self)
        case "integer": return DynamicGenerationSchema(type: Int.self)
        case "boolean": return DynamicGenerationSchema(type: Bool.self)
        default: return DynamicGenerationSchema(type: String.self)
        }
    }

    /// Decodes the photo the right way up.
    private static func cgImage(_ data: Data) throws -> CGImage {
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 2000]
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
            throw APIError.server("The photo couldn't be read.")
        }
        return img
    }

    @available(iOS 26.0, *)
    private static func describe(_ error: Error) -> String {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *), let text = describe27(error) { return text }
        #endif
        if let e = error as? LanguageModelSession.GenerationError {
            switch e {
            case .exceededContextWindowSize: return "This is too long for it."
            case .rateLimited, .concurrentRequests: return "Too many requests at once. Try again shortly."
            case .refusal, .guardrailViolation: return "It declined to answer this one."
            default: return e.localizedDescription
            }
        }
        return error.localizedDescription
    }

    #if compiler(>=6.4)
    @available(iOS 27.0, *)
    private static func describe27(_ error: Error) -> String? {
        if let e = error as? LanguageModelError {
            switch e {
            case .contextSizeExceeded: return "This is too long for it."
            case .rateLimited: return "Too many requests at once. Try again shortly."
            case .refusal, .guardrailViolation: return "It declined to answer this one."
            case .timeout: return "It took too long to answer."
            default: return e.localizedDescription
            }
        }
        if let e = error as? PrivateCloudComputeLanguageModel.Error {
            switch e {
            case .quotaLimitReached: return "Today's limit is used up."
            case .networkFailure: return "Couldn't reach Apple's private cloud."
            case .serviceUnavailable: return "Apple's private cloud is busy or down."
            default: return e.localizedDescription
            }
        }
        return nil
    }
    #endif
}
