import Foundation
import FoundationModels

/// Apple's on-device Foundation Model. Nothing leaves the Mac.
@MainActor
final class AppleBackend: Backend {
	let model = SystemLanguageModel.default
	let displayName = "Apple on-device model"
	let inputCharacterBudget: Int
	let commandOutputBudget = 2_000
	let defaultStatusInterval = 5.0

	init(config: Config) throws {
		switch model.availability {
		case .available:
			break
		case .unavailable(.deviceNotEligible):
			throw BackendError.message("this Mac doesn't support Apple Intelligence (an Apple silicon Mac is required).")
		case .unavailable(.appleIntelligenceNotEnabled):
			throw BackendError.message("Apple Intelligence is turned off. Turn it on in System Settings > Apple Intelligence & Siri.")
		case .unavailable(.modelNotReady):
			throw BackendError.message("the on-device model isn't ready yet (it may still be downloading). Try again later.")
		case .unavailable(let reason):
			throw BackendError.message("the on-device model is unavailable (\(reason)).")
		}
		// Rough budget: ~3 characters per token, leaving room for instructions and the answer.
		inputCharacterBudget = config.maxInputChars ?? max(1_000, (model.contextSize - 1_500) * 3)
	}

	func explain(instructions: String, prompt: String, onText: (String) -> Void) async throws {
		let session = LanguageModelSession(model: model, instructions: instructions)
		var printed = ""
		do {
			for try await snapshot in session.streamResponse(to: prompt) {
				let content = snapshot.content
				guard content.count > printed.count, content.hasPrefix(printed) else { continue }
				onText(String(content.dropFirst(printed.count)))
				printed = content
			}
		} catch {
			throw Self.translate(error)
		}
	}

	func makeChat(instructions: String) -> any ChatSession {
		AppleChat(model: model, instructions: instructions, outputBudget: commandOutputBudget)
	}

	static func translate(_ error: Error) -> Error {
		if case LanguageModelSession.GenerationError.exceededContextWindowSize = error {
			return BackendError.contextOverflow
		}
		if case LanguageModelSession.GenerationError.guardrailViolation = error {
			return BackendError.message("Apple's safety guardrails blocked this request.")
		}
		if #available(macOS 27.0, *) {
			if case LanguageModelError.contextSizeExceeded = error { return BackendError.contextOverflow }
			if case LanguageModelError.guardrailViolation = error {
				return BackendError.message("Apple's safety guardrails blocked this request.")
			}
		}
		return error
	}
}

@MainActor
final class AppleChat: ChatSession {
	let model: SystemLanguageModel
	let instructions: String
	let tool: AppleRunCommandTool
	var session: LanguageModelSession
	var firstMessage: String?

	init(model: SystemLanguageModel, instructions: String, outputBudget: Int) {
		self.model = model
		self.instructions = instructions
		self.tool = AppleRunCommandTool(outputBudget: outputBudget)
		self.session = LanguageModelSession(model: model, tools: [tool], instructions: instructions)
	}

	func send(_ message: String) async throws -> String {
		if firstMessage == nil { firstMessage = message }
		do {
			return try await session.respond(to: message).content
		} catch {
			let translated = AppleBackend.translate(error)
			guard case BackendError.contextOverflow = translated, let firstMessage else { throw translated }
			// The on-device context window is small. Start over, keeping the original goal.
			Terminal.write(Terminal.dim("(The conversation got too long for the on-device model, so it was reset. Your original goal was kept.)\n"))
			session = LanguageModelSession(model: model, tools: [tool], instructions: instructions)
			let retry = firstMessage == message ? message : "My original request was:\n\(firstMessage)\n\nNow: \(message)"
			do {
				return try await session.respond(to: retry).content
			} catch {
				throw AppleBackend.translate(error)
			}
		}
	}
}

struct AppleRunCommandTool: Tool {
	let name = RunCommandTool.name
	let description = RunCommandTool.description
	let outputBudget: Int

	@Generable
	struct Arguments {
		@Guide(description: "The exact shell command to run.")
		var command: String
		@Guide(description: "One short sentence that tells the user why you want to run it.")
		var reason: String
	}

	func call(arguments: Arguments) async throws -> String {
		await CommandRunner.shared.approveAndRun(
			command: arguments.command,
			reason: arguments.reason,
			outputBudget: outputBudget
		)
	}
}
