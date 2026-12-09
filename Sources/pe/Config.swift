import Foundation

/// Settings read from `~/.perc` and then `./.perc`.
/// Values in the current folder's file override values in the home folder's file.
struct Config {
	static let fileName = ".perc"
	static let knownKeys: Set<String> = ["provider", "model", "base_url", "api_key", "api_key_env", "max_input_chars", "status_interval"]

	var provider = "apple"
	var model: String?
	var baseURL: String?
	var apiKey: String?
	var apiKeyEnv: String?
	var maxInputChars: Int?
	var statusInterval: Double?
	/// The files that were read, in the order they were applied.
	var sources: [String] = []

	static func load() throws -> Config {
		var config = Config()
		let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(fileName).standardizedFileURL
		let local = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
			.appendingPathComponent(fileName).standardizedFileURL
		for url in [home, local] where !config.sources.contains(url.path) {
			guard FileManager.default.fileExists(atPath: url.path) else { continue }
			try config.apply(contentsOf: url)
			config.sources.append(url.path)
		}
		return config
	}

	private mutating func apply(contentsOf url: URL) throws {
		let text = try String(contentsOf: url, encoding: .utf8)
		for (index, rawLine) in text.components(separatedBy: .newlines).enumerated() {
			let line = rawLine.trimmingCharacters(in: .whitespaces)
			if line.isEmpty || line.hasPrefix("#") { continue }
			guard let equals = line.firstIndex(of: "=") else {
				throw ConfigError("\(url.path):\(index + 1): expected `key = value`")
			}
			let key = line[..<equals].trimmingCharacters(in: .whitespaces).lowercased()
			var value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
			if value.count >= 2, let first = value.first, first == value.last, first == "\"" || first == "'" {
				value = String(value.dropFirst().dropLast())
			}
			guard Config.knownKeys.contains(key) else {
				throw ConfigError("\(url.path):\(index + 1): unknown key `\(key)`")
			}
			switch key {
			case "provider": provider = value.lowercased()
			case "model": model = value
			case "base_url": baseURL = value
			case "api_key": apiKey = value
			case "api_key_env": apiKeyEnv = value
			case "max_input_chars":
				guard let number = Int(value), number > 0 else {
					throw ConfigError("\(url.path):\(index + 1): max_input_chars must be a positive number")
				}
				maxInputChars = number
			case "status_interval":
				guard let seconds = Double(value), seconds >= 0 else {
					throw ConfigError("\(url.path):\(index + 1): status_interval must be 0 or more seconds")
				}
				statusInterval = seconds
			default: break
			}
		}
	}

	/// The API key: `api_key` if set, otherwise the environment variable named by `api_key_env`,
	/// otherwise the provider's usual environment variable.
	func resolvedAPIKey(defaultEnv: String) -> String? {
		if let apiKey, !apiKey.isEmpty { return apiKey }
		let value = ProcessInfo.processInfo.environment[apiKeyEnv ?? defaultEnv]
		return (value?.isEmpty ?? true) ? nil : value
	}
}

struct ConfigError: LocalizedError {
	let message: String
	init(_ message: String) { self.message = message }
	var errorDescription: String? { message }
}
