import Foundation

/// Studio presentation only; saved identifiers and spoken input are never translated.
public enum StudioLocalization {
    public static let language: String = {
        let bundle = Bundle.main
        if let match = bundle.preferredLocalizations.first(where: { $0 == "en" || $0 == "ru" }) {
            return match
        }
        let primary = Locale.preferredLanguages.first?
            .split(whereSeparator: { $0 == "-" || $0 == "_" }).first
        return primary == "ru" ? "ru" : "en"
    }()
}

@inlinable
public func studioText(_ russian: @autoclosure () -> String, _ english: @autoclosure () -> String) -> String {
    StudioLocalization.language == "ru" ? russian() : english()
}
