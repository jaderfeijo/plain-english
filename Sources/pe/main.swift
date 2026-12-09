import Foundation

let version = "0.2.0"

let usage = """
	Usage:
	  <command> | pe [question]     Explain the piped input in plain English.
	  pe -i [goal]                  Chat with pe. It can run commands for you, after you approve each one.

	Options:
	  -i, --interactive   Start interactive mode. Optional piped input is used as context.
	  -h, --help          Show this help.
	  -v, --version       Show the version.

	Examples:
	  swift build 2>&1 | pe
	  git diff | pe "what changed?"
	  pe -i "free up some disk space"
	  cat crash.log | pe -i "help me fix this"

	Settings are read from ~/.perc and ./.perc. See the README for details.
	"""

struct Options {
	var interactive = false
	var text = ""
}

func parseOptions() -> Options {
	var options = Options()
	var words: [String] = []
	var endOfOptions = false
	for argument in CommandLine.arguments.dropFirst() {
		if endOfOptions || !words.isEmpty {
			words.append(argument)
			continue
		}
		switch argument {
		case "-h", "--help":
			print(usage)
			exit(0)
		case "-v", "--version":
			print(version)
			exit(0)
		case "-i", "--interactive":
			options.interactive = true
		case "--":
			endOfOptions = true
		default:
			if argument.hasPrefix("-") {
				fail("unknown option '\(argument)'. See --help.", code: 2)
			}
			words.append(argument)
		}
	}
	options.text = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
	return options
}

// MARK: - Explain mode

@MainActor
func collector(for backend: any Backend, budget: Int) -> InputCollector {
	InputCollector(
		backend: backend,
		budget: budget,
		statusInterval: config.statusInterval ?? backend.defaultStatusInterval
	)
}

@MainActor
func runExplain(backend: any Backend, question: String) async -> Never {
	if isatty(STDIN_FILENO) != 0 {
		Terminal.error(usage + "\n")
		exit(2)
	}
	guard let input = await collector(for: backend, budget: backend.inputCharacterBudget).collect(),
		!input.isEmpty
	else {
		fail("no input received. Pipe something in, e.g. `ls -la | pe`.", code: 2)
	}

	var budget = backend.inputCharacterBudget
	var attempts = 0
	while true {
		attempts += 1
		var printed = false
		var endsWithNewline = true
		do {
			let prompt = Prompts.explainPrompt(input: truncate(input, toCharacters: budget), question: question)
			try await backend.explain(instructions: Prompts.explain, prompt: prompt) { text in
				printed = true
				endsWithNewline = text.hasSuffix("\n")
				Terminal.write(text)
			}
			if !endsWithNewline { Terminal.write("\n") }
			exit(0)
		} catch {
			if case BackendError.contextOverflow = error, !printed, attempts < 4, budget > 1_000 {
				budget /= 2
				continue
			}
			if printed && !endsWithNewline { Terminal.write("\n") }
			fail(error.localizedDescription)
		}
	}
}

// MARK: - Interactive mode

@MainActor
func runInteractive(backend: any Backend, goal initialGoal: String) async -> Never {
	// Piped input becomes context. Then read the conversation from the keyboard.
	var context: String?
	if isatty(STDIN_FILENO) == 0 {
		if let piped = await collector(for: backend, budget: backend.inputCharacterBudget / 2).collect(),
			!piped.isEmpty {
			context = piped
		}
		guard freopen("/dev/tty", "r", stdin) != nil else {
			fail("interactive mode needs a terminal to read your replies from.")
		}
	}

	// Ctrl-C stops a running command. With no command running, it quits.
	signal(SIGINT, SIG_IGN)
	let interruptSource = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
	interruptSource.setEventHandler {
		if !CommandRunner.shared.interruptRunningCommand() {
			Terminal.write("\n")
			exit(130)
		}
	}
	interruptSource.resume()

	Terminal.write(Terminal.dim("pe \(version) · \(backend.displayName)\n"))
	Terminal.write(Terminal.dim("pe asks before running any command. Type 'exit' or press Ctrl-D to quit.\n"))
	if context != nil {
		Terminal.write(Terminal.dim("Using the piped input as context.\n"))
	}

	func prompt() -> String? {
		while true {
			Terminal.write("\n" + Terminal.bold("> "))
			guard let line = readLine() else {
				Terminal.write("\n")
				return nil
			}
			let trimmed = line.trimmingCharacters(in: .whitespaces)
			if ["exit", "quit"].contains(trimmed.lowercased()) { return nil }
			if !trimmed.isEmpty { return trimmed }
		}
	}

	var goal = initialGoal
	if goal.isEmpty {
		Terminal.write("\nWhat would you like to do?\n")
		guard let line = prompt() else { exit(0) }
		goal = line
	} else {
		Terminal.write("\n" + Terminal.bold("> ") + goal + "\n")
	}

	let chat = backend.makeChat(instructions: Prompts.interactive)
	var message = Prompts.firstMessage(goal: goal, context: context)
	while true {
		do {
			let reply = try await chat.send(message).trimmingCharacters(in: .whitespacesAndNewlines)
			if !reply.isEmpty {
				Terminal.write("\n\(reply)\n")
			}
		} catch {
			Terminal.error("\npe: \(error.localizedDescription)\n")
		}
		guard let next = prompt() else { exit(0) }
		message = next
	}
}

// MARK: - Entry point

let options = parseOptions()

let config: Config
do {
	config = try Config.load()
} catch {
	fail(error.localizedDescription)
}

let backend: any Backend
do {
	backend = try makeBackend(config: config)
} catch {
	fail(error.localizedDescription)
}

if options.interactive {
	await runInteractive(backend: backend, goal: options.text)
} else {
	await runExplain(backend: backend, question: options.text)
}
