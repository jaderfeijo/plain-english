import Foundation

/// Small helpers for writing to the terminal.
enum Terminal {
	static let colorEnabled: Bool = isatty(STDOUT_FILENO) != 0 && ProcessInfo.processInfo.environment["NO_COLOR"] == nil

	static func write(_ text: String) {
		FileHandle.standardOutput.write(Data(text.utf8))
	}

	static func error(_ text: String) {
		FileHandle.standardError.write(Data(text.utf8))
	}

	static func style(_ text: String, _ code: String) -> String {
		colorEnabled ? "\u{1B}[\(code)m\(text)\u{1B}[0m" : text
	}

	static func dim(_ text: String) -> String { style(text, "2") }
	static func bold(_ text: String) -> String { style(text, "1") }
	static func yellow(_ text: String) -> String { style(text, "33") }
	static func cyan(_ text: String) -> String { style(text, "36") }

	/// Writes raw bytes (command output) in a dim colour.
	static func writeDim(_ data: Data) {
		if colorEnabled { write("\u{1B}[2m") }
		FileHandle.standardOutput.write(data)
		if colorEnabled { write("\u{1B}[0m") }
	}
}

func fail(_ message: String, code: Int32 = 1) -> Never {
	Terminal.error("pe: \(message)\n")
	exit(code)
}

/// Removes ANSI escape sequences (colours, cursor movement) from terminal output.
func stripANSI(_ text: String) -> String {
	text.replacingOccurrences(
		of: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]|\u{1B}\\][^\u{07}\u{1B}]*(\u{07}|\u{1B}\\\\)|\u{1B}[@-Z\\\\-_]",
		with: "",
		options: .regularExpression
	)
}

/// Keeps the start and end of text that is too long.
/// The start usually says what the command is; the end usually holds the result or the error.
func truncate(_ text: String, toCharacters limit: Int) -> String {
	guard text.count > limit else { return text }
	let headCount = limit * 2 / 3
	let tailCount = limit - headCount
	let omitted = text.count - limit
	return "\(text.prefix(headCount))\n\n[... \(omitted) characters omitted ...]\n\n\(text.suffix(tailCount))"
}
