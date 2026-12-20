// swift-tools-version: 6.2

import PackageDescription

/// The spec checker every Hasala test package shares. Test-only: nothing in the app links it.
let package = Package(
  name: "HasalaSpec",
  platforms: [.iOS(.v26), .macOS(.v26)],
  products: [.library(name: "HasalaSpec", targets: ["HasalaSpec"])],
  targets: [
    .target(name: "HasalaSpec"),
    .testTarget(name: "HasalaSpecTests", dependencies: ["HasalaSpec"]),
  ]
)
