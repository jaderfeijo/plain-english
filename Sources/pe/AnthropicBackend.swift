import Foundation

/// Claude, through the Anthropic Messages API.
@MainActor
final class AnthropicBackend: Backend {
	static let apiVersion = "2026-10-21"
	static let defaultModel = "claude-opus-5-5"

	let baseURL: URL
	let model: String
	let apiKey: String
	let inputCharacterBudget: Int
	let commandOutputBudget = 30_000
	let defaultStatusInterval = 15.0
	var displayName: String { model }

	init(config: Config) throws {
		let base = config.baseURL ?? "https://api.anthropic.com"
		guard let url = URL(string: base.hasSuffix("/") ? String(base.dropLast()) : base) else {
			throw BackendError.message("invalid base_url `\(base)` in \(Config.fileName).")
		}
		guard let apiKey = config.resolvedAPIKey(defaultEnv: "ANTHROPIC_API_KEY") else {
			throw BackendError.message("no API key found. Set ANTHROPIC_API_KEY, or `api_key_env` in \(Config.fileName).")
		}
		self.baseURL = url
		self.model = config.model ?? Self.defaultModel
		self.apiKey = apiKey
		self.inputCharacterBudget = config.maxInputChars ?? 400_000
	}

	var endpoint: URL { baseURL.appendingPathComponent("v1/messages") }

	var headers: [String: String] {
		["x-api-key": apiKey, "anthropic-version": Self.apiVersion]
	}

	func explain(instructions: String, prompt: String, onText: (String) -> Void) async throws {
		let body: [String: Any] = [
			"model": model,
			"max_tokens": 16_000,
			"stream": true,
			"system": instructions,
			"messages": [["role": "user", "content": prompt]],
		]
		var stopReason: String?
		try await HTTP.stream(endpoint, headers: headers, body: body) { event in
			switch event["type"] as? String {
			case "content_block_delta":
				if let delta = event["delta"] as? [String: Any],
					delta["type"] as? String == "text_delta",
					let text = delta["text"] as? String {
					onText(text)
				}
			case "message_delta":
				if let delta = event["delta"] as? [String: Any] {
					stopReason = delta["stop_reason"] as? String ?? stopReason
				}
			case "error":
				let error = event["error"] as? [String: Any]
				throw BackendError.message("API error: \(error?["message"] as? String ?? "unknown")")
			default:
				break
			}
		}
		if stopReason == "refusal" {
			throw BackendError.message("the model declined to answer this request.")
		}
	}

	func makeChat(instructions: String) -> any ChatSession {
		AnthropicChat(backend: self, instructions: instructions)
	}
}

@MainActor
final class AnthropicChat: ChatSession {
	let backend: AnthropicBackend
	let instructions: String
	var messages: [[String: Any]] = []

	init(backend: AnthropicBackend, instructions: String) {
		self.backend = backend
		self.instructions = instructions
	}

	let tools: [[String: Any]] = [[
		"name": RunCommandTool.name,
		"description": RunCommandTool.description,
		"input_schema": RunCommandTool.jsonSchema,
		"strict": true,
	]]

	func send(_ message: String) async throws -> String {
		messages.append(["role": "user", "content": message])
		while true {
			let body: [String: Any] = [
				"model": backend.model,
				"max_tokens": 16_000,
				"system": instructions,
				"tools": tools,
				"messages": messages,
			]
			let response = try await HTTP.post(backend.endpoint, headers: backend.headers, body: body)
			let content = response["content"] as? [[String: Any]] ?? []
			let stopReason = response["stop_reason"] as? String
			// Keep the full content (including thinking blocks) so the conversation stays valid.
			messages.append(["role": "assistant", "content": content])

			let text = content
				.filter { $0["type"] as? String == "text" }
				.compactMap { $0["text"] as? String }
				.joined()

			if stopReason == "refusal" {
				return text.isEmpty ? "(The model declined to continue with this request.)" : text
			}
			guard stopReason == "tool_use" else {
				return text
			}
			if !text.isEmpty {
				Terminal.write(text + "\n")
			}
			var results: [[String: Any]] = []
			for block in content where block["type"] as? String == "tool_use" {
				let id = block["id"] as? String ?? ""
				let input = block["input"] as? [String: Any] ?? [:]
				if block["name"] as? String == RunCommandTool.name, let arguments = commandArguments(from: input) {
					let output = await CommandRunner.shared.approveAndRun(
						command: arguments.command,
						reason: arguments.reason,
						outputBudget: backend.commandOutputBudget
					)
					results.append(["type": "tool_result", "tool_use_id": id, "content": output])
				} else {
					results.append([
						"type": "tool_result", "tool_use_id": id, "is_error": true,
						"content": "Invalid tool call. Use run_command with a `command` string.",
					])
				}
			}
			// All results for one turn go back in a single user message.
			messages.append(["role": "user", "content": results])
		}
	}
}
