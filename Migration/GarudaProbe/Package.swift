// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "GarudaProbe",
  platforms: [.macOS(.v27)],
  products: [.executable(name: "GarudaProbe", targets: ["GarudaProbeCommand"])],
  dependencies: [
    .package(url: "https://github.com/grepjava/garuda.git", exact: "2.2.0"),
    .package(url: "https://github.com/brokenhandsio/swift-webauthn.git", exact: "1.0.0-beta.3"),
    .package(url: "https://github.com/apple/swift-crypto.git", exact: "5.1.1"),
    .package(url: "https://github.com/brokenhandsio/swift-cbor.git", exact: "0.3.0"),
  ],
  targets: [
    .target(
      name: "GarudaProbe",
      dependencies: [
        .product(name: "Garuda", package: "garuda"),
        .product(name: "GarudaPostgres", package: "garuda"),
        .product(name: "GarudaRedis", package: "garuda"),
      ]),
    .executableTarget(name: "GarudaProbeCommand", dependencies: ["GarudaProbe"]),
    .testTarget(
      name: "GarudaProbeTests",
      dependencies: [
        "GarudaProbe", .product(name: "GarudaTesting", package: "garuda"),
        .product(name: "WebAuthn", package: "swift-webauthn"),
        .product(name: "Crypto", package: "swift-crypto"),
        .product(name: "CBOR", package: "swift-cbor"),
      ]),
  ]
)
