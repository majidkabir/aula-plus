import NaturalLanguage
import SwiftUI
#if canImport(Translation)
import Translation
#endif
#if canImport(FoundationModels)
import FoundationModels
#endif
#if canImport(MLKitTranslate)
import MLKitTranslate
#endif

/// Danish → Persian or English with Google's ML Kit on the phone (the Danish language pack,
/// ~30 MB, is downloaded once; the text itself never leaves the phone).
@MainActor
enum PersianTranslator {
    #if canImport(MLKitTranslate)
    private static var translators: [String: Translator] = [:]
    #endif
    private static var cache: [String: String] = [:]

    static func translate(_ text: String, toEnglish: Bool = false) async throws -> String {
        let key = (toEnglish ? "en:" : "fa:") + text
        if let hit = cache[key] { return hit }
        #if canImport(MLKitTranslate)
        let target: TranslateLanguage = toEnglish ? .english : .persian
        let t = translators[target.rawValue] ?? Translator.translator(options: TranslatorOptions(sourceLanguage: .danish, targetLanguage: target))
        translators[target.rawValue] = t
        let conditions = ModelDownloadConditions(allowsCellularAccess: true, allowsBackgroundDownloading: true)
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            t.downloadModelIfNeeded(with: conditions) { @Sendable error in
                if let error { c.resume(throwing: error) } else { c.resume() }
            }
        }
        var out: [String] = []
        // Paragraph by paragraph keeps the layout.
        for p in text.components(separatedBy: "\n") {
            if p.trimmingCharacters(in: .whitespaces).isEmpty { out.append(p); continue }
            let line: String = try await withCheckedThrowingContinuation { c in
                t.translate(p) { @Sendable result, error in
                    if let result { c.resume(returning: result) }
                    else { c.resume(throwing: error ?? CocoaError(.featureUnsupported)) }
                }
            }
            out.append(line)
        }
        let joined = out.joined(separator: "\n")
        cache[key] = joined
        return joined
        #else
        throw CocoaError(.featureUnsupported)
        #endif
    }
}

/// The language the "Oversæt" button translates into (Settings → "Oversæt til").
enum TranslateTarget: String, CaseIterable, Identifiable {
    case en, fa
    var id: String { rawValue }
    static let key = "translateTo"

    /// The setting, else Persian when the app runs in Persian, else English.
    static func current(_ stored: String? = UserDefaults.standard.string(forKey: key)) -> TranslateTarget {
        if let stored, let t = TranslateTarget(rawValue: stored) { return t }
        return Bundle.main.preferredLocalizations.first == "fa" ? .fa : .en
    }

    var name: String { self == .en ? "English" : "فارسی" }
    var isRTL: Bool { self == .fa }
    /// For Apple Intelligence.
    var modelLanguage: String { self == .en ? "English" : "Persian (Farsi), in Persian script" }
}

/// Small "Oversæt" button under Danish text. Shows the translation inline; tap again for the original.
/// English: Apple's Translate (iOS 18+), else Apple Intelligence. Persian: Google's ML Kit
/// (Apple's Translate has no Persian), else Apple Intelligence. The text never leaves the phone.
struct TranslateButton: View {
    let html: String
    @AppStorage(TranslateTarget.key) private var stored = ""
    @State private var results: [TranslateTarget: String] = [:]
    @State private var showing = false
    @State private var busy = false
    @State private var failed: String?
    @State private var request = false   // runs Apple Translate (iOS 18+)
    @Environment(\.layoutDirection) private var direction

    private var target: TranslateTarget { TranslateTarget.current(stored.isEmpty ? nil : stored) }

    var body: some View {
        let text = HTML.plainText(html).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > 3, Self.isDanish(text) {
            VStack(alignment: .leading, spacing: 4) {
                if showing, let result = results[target] {
                    // The translation reads in its own direction, whatever the app's layout is.
                    let natural = (direction == .rightToLeft) == target.isRTL
                    Text(result).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                        .multilineTextAlignment(natural ? .leading : .trailing)
                        .frame(maxWidth: .infinity, alignment: natural ? .leading : .trailing)
                }
                Button { tap(text) } label: {
                    HStack(spacing: 4) {
                        if busy { ProgressView().controlSize(.mini) } else { Image(systemName: "translate") }
                        Text(failed.map { LocalizedStringKey($0) } ?? (showing ? "Vis original" : "Oversæt"))
                    }
                    .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .tint(Color.brand)
                .disabled(busy)
                .accessibilityHint(Text("Viser teksten oversat"))
            }
            .modifier(AppleTranslate(request: $request, text: text) { result in
                busy = false
                if let result { results[.en] = result; showing = true } else { Task { await viaModel(text, .en) } }
            })
            .onChange(of: stored) { _, _ in showing = false; failed = nil }
        }
    }

    private func tap(_ text: String) {
        if showing { showing = false; return }
        if results[target] != nil { showing = true; return }
        failed = nil
        busy = true
        let target = target
        guard target == .en else {
            Task {
                // Google's on-device translator first; Apple Intelligence if that fails.
                if let r = try? await PersianTranslator.translate(text) {
                    results[.fa] = r; showing = true; busy = false
                } else {
                    await viaModel(text, .fa)
                }
            }
            return
        }
        if #available(iOS 18.0, *) {
            Task {
                let status = await LanguageAvailability().status(from: Locale.Language(identifier: "da"),
                                                                 to: Locale.Language(identifier: "en"))
                if status == .unsupported { await viaModel(text, .en) }
                else { request = true }
            }
        } else {
            Task { await viaModel(text, .en) }
        }
    }

    /// Apple Intelligence on the phone (Danish since iOS 26.1).
    private func viaModel(_ text: String, _ target: TranslateTarget) async {
        defer { busy = false }
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *), AIModel.onDevice {
            do {
                let session = LanguageModelSession(instructions:
                    "Translate the user's text from Danish to \(target.modelLanguage). Keep names, dates, times and line breaks. Output only the translation.")
                results[target] = try await session.respond(to: String(text.prefix(4000))).content
                showing = true
                return
            } catch {}
        }
        #endif
        failed = target == .fa
            ? String(localized: "Oversættelse til persisk kræver Apple Intelligence på denne iPhone")
            : String(localized: "Oversættelse virker ikke på denne iPhone")
    }

    /// Danish, or Norwegian (the two are easy to mix up and Aula writes Danish).
    static func isDanish(_ text: String) -> Bool {
        let r = NLLanguageRecognizer()
        r.languageConstraints = [.danish, .norwegian, .english, .swedish, .german]
        r.processString(String(text.prefix(600)))
        return r.dominantLanguage == .danish || r.dominantLanguage == .norwegian
    }
}

/// Runs Apple's Translate when `request` is set; reports nil when it can't (then the caller tries Apple Intelligence).
private struct AppleTranslate: ViewModifier {
    @Binding var request: Bool
    let text: String
    let done: (String?) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.translationTask(request ? TranslationSession.Configuration(source: .init(identifier: "da"), target: .init(identifier: "en")) : nil) { session in
                // The session is only used here, one call at a time.
                nonisolated(unsafe) let session = session
                do {
                    let paragraphs = text.components(separatedBy: "\n")
                    var out: [String] = []
                    for p in paragraphs {
                        out.append(p.trimmingCharacters(in: .whitespaces).isEmpty ? p : try await session.translate(p).targetText)
                    }
                    await MainActor.run { done(out.joined(separator: "\n")); request = false }
                } catch {
                    await MainActor.run { done(nil); request = false }
                }
            }
        } else {
            content
        }
    }
}
