import Foundation

/// Any server that speaks the OpenAI Chat Completions API:
/// OpenAI, Ollama, LM Studio, OpenRouter, llama.cpp and others.
@MainActor
final class OpenAIBackend: Backend {
	let baseURL: URL
	let model: String
	let apiKey: String?
	let inputCharacterBudget: Int
	let commandOutputBudget = 20_000
	let defaultStatusInterval = 15.0
	var displayName: String { "\(model) via \(baseURL.host() ?? "OpenAI-compatible API")" }

	init(config: Config) throws {
		guard let model = config.model, !model.isEmpty else {
			throw BackendError.message("provider `openai` needs a `model` in \(Config.fileName).")
		}
		let base = config.baseURL ?? "https://api.openai.com/v1"
		guard let url = URL(string: base.hasSuffix("/") ? String(base.dropLast()) : base) else {
			throw BackendError.message("invalid base_url `\(base)` in \(Config.fileName).")
		}
		self.baseURL = url
		self.model = model
		self.apiKey = config.resolvedAPIKey(defaultEnv: "OPENAI_API_KEY")
		// Local servers (e.g. Ollama) don't need a key; only require one for the default endpoint.
		if apiKey == nil && config.baseURL == nil {
			throw BackendError.message("no API key found. Set OPENAI_API_KEY, or `api_key_env` in \(Config.fileName).")
		}
		self.inputCharacterBudget = config.maxInputChars ?? 100_000
	}

	var endpoint: URL { baseURL.appendingPathComponent("chat/completions") }

	var headers: [String: String] {
		guard let apiKey else { return [:] }
		return ["authorization": "Bearer \(apiKey)"]
	}

	func explain(instructions: String, prompt: String, onText: (String) -> Void) async throws {
		let body: [String: Any] = [
			"model": model,
			"stream": true,
			"messages": [
				["role": "system", "content": instructions],
				["role": "user", "content": prompt],
			],
		]
		try await HTTP.stream(endpoint, headers: headers, body: body) { event in
			if let error = event["error"] as? [String: Any] {
				throw BackendError.message("API error: \(error["message"] as? String ?? "unknown")")
			}
			guard let choices = event["choices"] as? [[String: Any]],
				let delta = choices.first?["delta"] as? [String: Any],
				let text = delta["content"] as? String, !text.isEmpty
			else { return }
			onText(text)
		}
	}

	func makeChat(instructions: String) -> any ChatSession {
		OpenAIChat(backend: self, instructions: instructions)
	}
}

@MainActor
final class OpenAIChat: ChatSession {
	let backend: OpenAIBackend
	var messages: [[String: Any]]

	init(backend: OpenAIBackend, instructions: String) {
		self.backend = backend
		self.messages = [["role": "system", "content": instructions]]
	}

	let tools: [[String: Any]] = [[
		"type": "function",
		"function": [
			"name": RunCommandTool.name,
			"description": RunCommandTool.description,
			"parameters": RunCommandTool.jsonSchema,
		],
	]]

	func send(_ message: String) async throws -> String {
		messages.append(["role": "user", "content": message])
		while true {
			let body: [String: Any] = ["model": backend.model, "messages": messages, "tools": tools]
			let response = try await HTTP.post(backend.endpoint, headers: backend.headers, body: body)
			guard let choices = response["choices"] as? [[String: Any]],
				let reply = choices.first?["message"] as? [String: Any]
			else {
				throw BackendError.message("unexpected response from the model.")
			}
			messages.append(reply)

			let toolCalls = reply["tool_calls"] as? [[String: Any]] ?? []
			if toolCalls.isEmpty {
				return reply["content"] as? String ?? ""
			}
			if let text = reply["content"] as? String, !text.isEmpty {
				Terminal.write(text + "\n")
			}
			for call in toolCalls {
				let id = call["id"] as? String ?? ""
				let function = call["function"] as? [String: Any] ?? [:]
				let rawArguments = function["arguments"] as? String ?? "{}"
				let input = (try? JSONSerialization.jsonObject(with: Data(rawArguments.utf8)) as? [String: Any]) ?? [:]
				let result: String
				if function["name"] as? String == RunCommandTool.name, let arguments = commandArguments(from: input) {
					result = await CommandRunner.shared.approveAndRun(
						command: arguments.command,
						reason: arguments.reason,
						outputBudget: backend.commandOutputBudget
					)
				} else {
					result = "Error: invalid tool call. Use run_command with a `command` string."
				}
				messages.append(["role": "tool", "tool_call_id": id, "content": result])
			}
		}
	}
}
