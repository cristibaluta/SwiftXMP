// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "SwiftXMP",
    platforms: [
        .macOS("14.6"),
        .iOS("17.6")
    ],
    products: [
        .library(name: "SwiftXMP", targets: ["SwiftXMP"])
    ],
    targets: [
        .target(name: "SwiftXMP"),
        .testTarget(name: "SwiftXMPTests",
                    dependencies: ["SwiftXMP"],
                    exclude: ["xmps"], // local-only samples, see xmps/.gitignore
                    resources: [.copy("Fixtures")])
    ]
)
