import CoreGraphics
import Foundation
// Xcode 26 ships FoundationModels, but image attachments require the Xcode 27 SDK.
#if compiler(>=6.4) && canImport(FoundationModels)
import FoundationModels
#endif

/// Reads an imprint with Apple's on-device model (iOS 27, Apple Intelligence
/// on). Vision's text reader misses stamped two-line and curved imprints
/// (`44` over `291`, `J` over `44`, `MINOXIDIL` round the edge); on the saved
/// test photos the model read them. Runs on the phone; nothing leaves it.
/// It can also invent text (it once read MINOXIDIL as AMOXICILLIN 250 MG),
/// so its reading is one candidate among Vision's, matched against the index
/// like the rest, and the person still confirms against the pill.
public enum ModelReader {
    /// Nil when the model can be used; otherwise why not, for the note sheet.
    public static var unavailableReason: String? {
        #if compiler(>=6.4) && canImport(FoundationModels)
        if #available(iOS 27.0, macOS 27.0, *) {
            let model = SystemLanguageModel.default
            switch model.availability {
            case .available:
                return model.capabilities.contains(.vision) ? nil : "The on-device model on this phone does not read images."
            case .unavailable(let reason):
                return "Apple Intelligence is not available (\(reason))."
            }
        }
        return "Reading with the on-device model needs iOS 27 or macOS 27."
        #else
        return "This build uses Vision OCR. Model-based image reading requires a build made with Xcode 27 or later."
        #endif
    }

    private static let instructions = """
        You read the letters, numbers and symbols stamped or printed on a pill or tablet in a photo. \
        Report exactly what is on the pill, each line of text separated by a semicolon, \
        reading curved text around the edge in order. Do not guess the drug; report only the marks. \
        If you cannot read anything, answer NONE.
        """

    /// The imprint as the model reads it, lines separated by ";", or nil.
    /// About a second on a recent phone.
    public static func read(_ image: CGImage) async -> String? {
        guard unavailableReason == nil else { return nil }
        #if compiler(>=6.4) && canImport(FoundationModels)
        if #available(iOS 27.0, macOS 27.0, *) {
            let session = LanguageModelSession(model: .default, instructions: instructions)
            let response: LanguageModelSession.Response<String>
            do {
                response = try await session.respond {
                    "What is stamped on this pill?"
                    Attachment(image)
                }
            } catch {
                return nil
            }
            let text = response.content
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: ";. "))
            guard !text.isEmpty, text.uppercased() != "NONE", text.count <= 60 else { return nil }
            return text
        }
        #endif
        return nil
    }
}
