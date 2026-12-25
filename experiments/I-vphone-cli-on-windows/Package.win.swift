// swift-tools-version:6.0
// vphone-windows: vphone-cli's firmware tooling on Windows. Made from the Linux package by port.py.
import PackageDescription
import Foundation

let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let inc: [CSetting] = [.unsafeFlags(["-I\(here)/clibs/include"])]
let lib: LinkerSetting = .unsafeFlags(["-L\(here)/clibs/lib"])
let swift6: [SwiftSetting] = [
    .swiftLanguageMode(.v5),
    .unsafeFlags(["-Xfrontend", "-import-module", "-Xfrontend", "VLDarwin",
                  "-Xfrontend", "-import-module", "-Xfrontend", "FoundationNetworking", "-suppress-warnings"]),
]
let v5: [SwiftSetting] = [.swiftLanguageMode(.v5), .unsafeFlags(["-suppress-warnings"])]

let package = Package(
    name: "vphone-windows-create",
    dependencies: [
        .package(url: "https://github.com/apple/swift-crypto.git", exact: "3.15.1"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", exact: "1.3.1"),
        .package(path: "../pkgs/MachOKit"),
        .package(url: "https://github.com/Lakr233/libcapstone-spm.git", exact: "0.1.3"),
    ],
    targets: [
        .target(name: "VLCryptoKit", dependencies: [.product(name: "Crypto", package: "swift-crypto")], path: "Shims/VLCryptoKit", swiftSettings: v5),
        .target(name: "AppleArchive", dependencies: ["System"], path: "Shims/AppleArchive", swiftSettings: v5),
        .target(name: "System", path: "Shims/System", swiftSettings: v5),
        .target(name: "WinPosix", path: "Shims/WinPosix"),
        .target(name: "VLDarwin", dependencies: ["WinPosix"], path: "Shims/VLDarwin", swiftSettings: v5),
        .target(name: "lzfse", path: "Shims/lzfse"),
        .target(name: "VLCompression", dependencies: ["lzfse"], path: "Shims/VLCompression", cSettings: inc,
                linkerSettings: [lib, .linkedLibrary("z"), .linkedLibrary("lzma")]),
        .target(name: "VLCoreGraphics", path: "Shims/VLCoreGraphics", swiftSettings: v5),
        .target(name: "VLMachO", dependencies: [.product(name: "MachOKitC", package: "MachOKit")], path: "Shims/VLMachO", swiftSettings: v5),
        .target(name: "VLCoreServices", path: "Shims/VLCoreServices", swiftSettings: v5),
        .target(name: "VLos", path: "Shims/VLos", swiftSettings: v5),
        .target(name: "VLUniformTypeIdentifiers", path: "Shims/VLUniformTypeIdentifiers", swiftSettings: v5),
        .systemLibrary(name: "VLzlib", path: "Shims/VLzlib"),
        .systemLibrary(name: "libarchive", path: "Shims/libarchive"),
        .target(name: "ArchiveKit", dependencies: ["libarchive"], path: "Shims/ArchiveKit", swiftSettings: v5, linkerSettings: [lib]),
        .target(name: "Img4OpenSSL", path: "Shims/Img4OpenSSL", cSettings: inc, linkerSettings: [lib, .linkedLibrary("crypto")]),
        .target(name: "Img4tool", dependencies: ["VLCryptoKit", "VLDarwin", "VLCompression", "Img4OpenSSL"], path: "Vendor/Img4tool", exclude: ["LICENSE", "README.md"], swiftSettings: v5),

        .target(name: "VPhonePatchKit", dependencies: ["VLCryptoKit", "VLDarwin", .product(name: "Capstone", package: "libcapstone-spm")], path: "Sources/VPhonePatchKit", swiftSettings: swift6),
        .target(name: "VPhoneCoreKit", dependencies: ["VLCryptoKit", .product(name: "_CryptoExtras", package: "swift-crypto"), "VLDarwin", "VLCompression", "VLCoreGraphics", "VLCoreServices", "VLUniformTypeIdentifiers", .product(name: "ArgumentParser", package: "swift-argument-parser")], path: "Sources/VPhoneCoreKit", swiftSettings: swift6),
        .target(name: "VPhoneSign", dependencies: ["VLCryptoKit", "VLDarwin", "VLMachO"], path: "Sources/VPhoneSign", swiftSettings: swift6),
        .target(name: "VPhoneArchiveKit", dependencies: ["VLCryptoKit", "VLDarwin", "ArchiveKit", "VPhoneCoreKit", "AppleArchive"], path: "Sources/VPhoneArchiveKit", swiftSettings: swift6),
        .target(name: "FirmwarePatcher", dependencies: ["VLCryptoKit", "VLDarwin", "Img4tool", "VPhonePatchKit", "VPhoneCoreKit", "VPhoneSign", "VPhoneArchiveKit", "VLos", "VLMachO", .product(name: "MachOKit", package: "MachOKit")], path: "Sources/FirmwarePatcher", swiftSettings: swift6),
        .target(name: "VPhoneRestore", dependencies: ["VLzlib", "VLCryptoKit", "VLDarwin", "VPhoneCoreKit"], path: "Sources/VPhoneRestore", swiftSettings: swift6),
        .executableTarget(name: "vphone-cli", dependencies: ["VPhoneRestore", "VLCryptoKit", "VLDarwin", "Img4tool", "VPhonePatchKit", "VPhoneCoreKit", "VPhoneSign", "VPhoneArchiveKit", "FirmwarePatcher", "VLzlib", .product(name: "ArgumentParser", package: "swift-argument-parser"), .product(name: "MachOKit", package: "MachOKit")], path: "Sources/VPhoneCommand", swiftSettings: swift6, linkerSettings: [lib]),
    ]
)
