// swift-tools-version: 6.4
import PackageDescription

let package = Package(
  name: "App",
  platforms: [.macOS(.v27)],
  products: [.executable(name: "App", targets: ["App"])],
  dependencies: [
    .package(url: "https://github.com/grepjava/garuda.git", exact: "2.2.0"),
    .package(url: "https://github.com/brokenhandsio/swift-cbor.git", exact: "0.3.0"),
    .package(url: "https://github.com/apple/swift-crypto.git", from: "5.1.1"),
    .package(url: "https://github.com/apple/swift-configuration.git", from: "1.5.0"),
    .package(url: "https://github.com/apple/swift-log.git", from: "1.17.2"),
    .package(url: "https://github.com/apple/swift-distributed-tracing.git", from: "1.7.4"),
    .package(url: "https://github.com/apple/swift-metrics.git", from: "2.8.0"),
    .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.8.2"),
    .package(url: "https://github.com/swift-otel/swift-otel.git", from: "1.6.1"),
    .package(url: "https://github.com/zunda-pixel/swift-currency.git", from: "0.0.1"),
    .package(url: "https://github.com/brokenhandsio/swift-webauthn.git", exact: "1.0.0-beta.3"),
  ],
  targets: [
    .executableTarget(
      name: "App",
      dependencies: [
        .product(name: "Garuda", package: "garuda"),
        .product(name: "GarudaPostgres", package: "garuda"),
        .product(name: "GarudaRedis", package: "garuda"),
        .product(name: "Crypto", package: "swift-crypto"),
        .product(name: "CBOR", package: "swift-cbor"),
        .product(name: "Configuration", package: "swift-configuration"),
        .product(name: "Logging", package: "swift-log"),
        .product(name: "Tracing", package: "swift-distributed-tracing"),
        .product(name: "Metrics", package: "swift-metrics"),
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
        .product(name: "WebAuthn", package: "swift-webauthn"),
        .product(name: "Currency", package: "swift-currency"),
        .product(name: "OTel", package: "swift-otel"),
      ],
      swiftSettings: [
        .swiftLanguageMode(.v6),
        .enableUpcomingFeature("ExistentialAny"),
        .enableUpcomingFeature("InternalImportsByDefault"),
        .enableUpcomingFeature("MemberImportVisibility"),
        .enableUpcomingFeature("InferIsolatedConformances"),
        .enableUpcomingFeature("ImmutableWeakCaptures"),
        .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
        .strictMemorySafety(),
        .treatAllWarnings(as: .error),
      ]),
    .testTarget(
      name: "AppTests",
      dependencies: [
        .target(name: "App"),
        .product(name: "InMemoryTracing", package: "swift-distributed-tracing"),
        .product(name: "Crypto", package: "swift-crypto"),
        .product(name: "CBOR", package: "swift-cbor"),
        .product(name: "GarudaTesting", package: "garuda"),
        .product(name: "OTel", package: "swift-otel"),
      ]),
  ]
)
