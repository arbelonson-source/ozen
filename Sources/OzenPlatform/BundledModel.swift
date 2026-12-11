import Foundation

enum BundledModel {
    static func locate(_ name: String) -> URL? {
        Bundle.module.url(forResource: name, withExtension: "mlmodelc")
    }
}
