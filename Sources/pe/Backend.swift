import Foundation

/// A language model that can explain text and hold a conversation with tools.
@MainActor
protocol Backend {
	/// A short name for the model, shown in interactive mode.
	var displayName: String { get }
	/// How many characters of piped input to send before trimming.
	var inputCharacterBudget: Int { get }
	/// How many characters of a command's output to give back to the model.
	var commandOutputBudget: Int { get }
	/// Default seconds between live status updates while input is still arriving.
	var defaultStatusInterval: Double { get }

	/// Streams an answer for a single prompt. Calls `onText` with each new piece of text.
	func explain(instructions: String, prompt: String, onText: (String) -> Void) async throws

	/// Starts a multi-turn conversation in which the model may call `run_command`.
	func makeChat(instructions: String) -> any ChatSession
}

extension Backend {
	/// Returns the whole answer for a single prompt.
	func complete(instructions: String, prompt: String) async throws -> String {
		var text = ""
		try await explain(instructions: instructions, prompt: prompt) { text += $0 }
		return text
	}
}

@MainActor
protocol ChatSession: AnyObject {
	/// Sends a user message, runs any approved commands the model asks for, and returns the reply.
	func send(_ message: String) async throws -> String
}

enum BackendError: LocalizedError {
	case contextOverflow
	case message(String)

	var errorDescription: String? {
		switch self {
		case .contextOverflow: "the input is too long for the model."
		case .message(let text): text
		}
	}
}

/// The tool every backend offers to the model in interactive mode.
enum RunCommandTool {
	static let name = "run_command"
	static let description = """
		Run a shell command on the user's Mac and get back its exit code and output. \
		The user sees the command and must approve it before it runs.
		"""
	static let commandDescription = "The exact shell command to run."
	static let reasonDescription = "One short sentence that tells the user why you want to run it."

	/// JSON Schema used by the HTTP providers.
	static var jsonSchema: [String: Any] { [
		"type": "object",
		"properties": [
			"command": ["type": "string", "description": commandDescription],
			"reason": ["type": "string", "description": reasonDescription],
		],
		"required": ["command", "reason"],
		"additionalProperties": false,
	] }
}

@MainActor
func makeBackend(config: Config) throws -> any Backend {
	switch config.provider {
	case "apple":
		return try AppleBackend(config: config)
	case "openai":
		return try OpenAIBackend(config: config)
	case "anthropic":
		return try AnthropicBackend(config: config)
	default:
		throw BackendError.message("unknown provider `\(config.provider)` in \(Config.fileName). Use apple, openai or anthropic.")
	}
}

// MARK: - HTTP

@MainActor
enum HTTP {
	static func request(_ url: URL, headers: [String: String], body: [String: Any]) throws -> URLRequest {
		var request = URLRequest(url: url)
		request.httpMethod = "POST"
		request.timeoutInterval = 600
		request.setValue("application/json", forHTTPHeaderField: "content-type")
		for (name, value) in headers {
			request.setValue(value, forHTTPHeaderField: name)
		}
		request.httpBody = try JSONSerialization.data(withJSONObject: body)
		return request
	}

	/// Sends a request and returns the decoded JSON object.
	static func post(_ url: URL, headers: [String: String], body: [String: Any]) async throws -> [String: Any] {
		let (data, response) = try await URLSession.shared.data(for: request(url, headers: headers, body: body))
		let status = (response as? HTTPURLResponse)?.statusCode ?? 0
		guard (200..<300).contains(status) else {
			throw apiError(status: status, body: data)
		}
		guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
			throw BackendError.message("unexpected response from \(url.host() ?? "the server").")
		}
		return object
	}

	/// Sends a streaming request and calls `onEvent` with each server-sent event's JSON payload.
	static func stream(
		_ url: URL,
		headers: [String: String],
		body: [String: Any],
		onEvent: ([String: Any]) throws -> Void
	) async throws {
		let (bytes, response) = try await URLSession.shared.bytes(for: request(url, headers: headers, body: body))
		let status = (response as? HTTPURLResponse)?.statusCode ?? 0
		guard (200..<300).contains(status) else {
			var data = Data()
			for try await byte in bytes { data.append(byte) }
			throw apiError(status: status, body: data)
		}
		for try await line in bytes.lines {
			guard line.hasPrefix("data:") else { continue }
			let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
			if payload == "[DONE]" { break }
			guard let data = payload.data(using: .utf8),
				let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
			else { continue }
			try onEvent(event)
		}
	}

	static func apiError(status: Int, body: Data) -> BackendError {
		var message = String(decoding: body, as: UTF8.self)
		if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
			let error = object["error"] as? [String: Any],
			let text = error["message"] as? String {
			message = text
		}
		let lowered = message.lowercased()
		if lowered.contains("context length") || lowered.contains("context_length") || lowered.contains("context window")
			|| lowered.contains("prompt is too long") || lowered.contains("too many tokens") {
			return .contextOverflow
		}
		return .message("API error \(status): \(message)")
	}
}

/// Turns a tool call's JSON arguments into a command and reason.
func commandArguments(from input: [String: Any]) -> (command: String, reason: String)? {
	guard let command = input["command"] as? String, !command.isEmpty else { return nil }
	return (command, input["reason"] as? String ?? "")
}
