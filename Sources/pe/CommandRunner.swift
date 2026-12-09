import Foundation

/// Shows each command the model wants to run, asks the user to approve it, and runs it.
/// There is deliberately no way to skip the approval.
final class CommandRunner: @unchecked Sendable {
	static let shared = CommandRunner()

	private let lock = NSLock()
	private var running: Process?

	enum Decision {
		case approved
		case declined
		case feedback(String)
	}

	/// Sends Ctrl-C to the running command. Returns false if no command is running.
	func interruptRunningCommand() -> Bool {
		lock.lock()
		defer { lock.unlock() }
		guard let running, running.isRunning else { return false }
		running.interrupt()
		return true
	}

	func approveAndRun(command: String, reason: String, outputBudget: Int) async -> String {
		switch ask(command: command, reason: reason) {
		case .declined:
			return "The user declined to run this command."
		case .feedback(let text):
			return "The user declined to run this command and said: \(text)"
		case .approved:
			let (status, output) = await run(command)
			let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
			Terminal.write(Terminal.dim(status == 0 ? "✓ done\n" : "✗ exit code \(status)\n"))
			let shown = trimmed.isEmpty ? "(no output)" : truncate(trimmed, toCharacters: outputBudget)
			return "Exit code: \(status)\nOutput:\n\(shown)"
		}
	}

	private func ask(command: String, reason: String) -> Decision {
		Terminal.write("\n")
		if !reason.isEmpty {
			Terminal.write(Terminal.dim("  \(reason)\n"))
		}
		Terminal.write("  " + Terminal.cyan("$ \(command)") + "\n")
		Terminal.write(Terminal.yellow("  Run this command? [y/N, or say what to do instead] "))
		guard let answer = readLine()?.trimmingCharacters(in: .whitespaces) else {
			Terminal.write("\n")
			return .declined
		}
		switch answer.lowercased() {
		case "y", "yes":
			return .approved
		case "", "n", "no":
			return .declined
		default:
			return .feedback(answer)
		}
	}

	private func run(_ command: String) async -> (Int32, String) {
		let process = Process()
		process.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
		process.arguments = ["-c", command]
		process.standardInput = FileHandle.nullDevice
		let pipe = Pipe()
		process.standardOutput = pipe
		process.standardError = pipe

		let collected = OutputBuffer()
		pipe.fileHandleForReading.readabilityHandler = { handle in
			let data = handle.availableData
			guard !data.isEmpty else { return }
			collected.append(data)
			Terminal.writeDim(data)
		}

		do {
			try process.run()
		} catch {
			pipe.fileHandleForReading.readabilityHandler = nil
			return (-1, "Failed to start the command: \(error.localizedDescription)")
		}
		setRunning(process)

		await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
			DispatchQueue.global().async {
				process.waitUntilExit()
				// Give the reader a moment to drain what's left in the pipe.
				Thread.sleep(forTimeInterval: 0.1)
				continuation.resume()
			}
		}
		pipe.fileHandleForReading.readabilityHandler = nil
		setRunning(nil)
		return (process.terminationStatus, collected.text)
	}

	private func setRunning(_ process: Process?) {
		lock.lock()
		running = process
		lock.unlock()
	}
}

private final class OutputBuffer: @unchecked Sendable {
	private let lock = NSLock()
	private var data = Data()

	func append(_ chunk: Data) {
		lock.lock()
		data.append(chunk)
		lock.unlock()
	}

	var text: String {
		lock.lock()
		defer { lock.unlock() }
		return stripANSI(String(decoding: data, as: UTF8.self))
	}
}
