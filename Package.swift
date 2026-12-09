// swift-tools-version: 6.2
import PackageDescription

let package = Package(
	name: "pe",
	platforms: [
		.macOS(.v26)
	],
	products: [
		.executable(name: "pe", targets: ["pe"])
	],
	targets: [
		.executableTarget(name: "pe")
	]
)
