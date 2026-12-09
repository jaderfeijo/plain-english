// swift-tools-version: 6.2
import PackageDescription

let package = Package(
	name: "plain-english",
	platforms: [
		.macOS(.v26)
	],
	products: [
		.executable(name: "plain-english", targets: ["plain-english"])
	],
	targets: [
		.executableTarget(name: "plain-english")
	]
)
