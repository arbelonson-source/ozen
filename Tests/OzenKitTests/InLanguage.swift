import Foundation
@testable import OzenKit

func inLanguage<R>(_ language: UILanguage, _ body: () throws -> R) rethrows -> R {
    try Localization.$override.withValue(language) {
        try Localization.$localeOverride.withValue(Locale(identifier: "en_MA"), operation: body)
    }
}
