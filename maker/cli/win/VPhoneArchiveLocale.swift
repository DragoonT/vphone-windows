// vphone-windows: the C runtime has a UTF-8 locale, for the whole program.
import VLDarwin

private let utf8Locale: Bool = setlocale(LC_CTYPE, ".UTF-8") != nil

func withArchiveLocale<T>(_ body: () throws -> T) rethrows -> T {
    _ = utf8Locale
    return try body()
}
