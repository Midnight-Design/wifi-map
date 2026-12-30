// swift-tools-version: 5.10
import PackageDescription
let package = Package(
    name: "SurveyKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "SurveyKit", targets: ["SurveyKit"])],
    targets: [
        .target(name: "SurveyKit"),
        .testTarget(name: "SurveyKitTests", dependencies: ["SurveyKit"]),
    ]
)
