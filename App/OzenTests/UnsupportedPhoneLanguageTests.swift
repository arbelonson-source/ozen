import Foundation
import Testing

@Suite("Phone in a language Ozen doesn't have")
struct UnsupportedPhoneLanguageTests {
    @Test("The words iOS draws itself fall back to English, like the app's own")
    func systemWords() {
        #expect(Bundle.main.developmentLocalization == "en")
    }
}
