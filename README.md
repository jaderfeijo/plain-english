# pe: plain English for your terminal

`pe` explains command output in plain English. It can also chat with you and run commands on your behalf, after you approve each one.

By default it uses Apple's on-device Foundation Model (Apple Intelligence), so nothing leaves your Mac and you need no API key. You can switch to OpenAI, Claude, or a local model such as Ollama in a config file.

## Explain mode

Pipe any output into `pe`:

```sh
swift build 2>&1 | pe
```

Add a question to ask about something specific:

```sh
git diff | pe "what changed, and is anything risky?"
kubectl get pods | pe why is one of these restarting
```

Tip: most tools write errors to stderr. Add `2>&1` to pipe those in too.

The answer streams to stdout. Errors go to stderr.

### Live status while a command runs

You can pipe in a command that takes a while, such as a build or an install. While it runs, `pe` shows a status on stderr:

```
⠹ Compiling the networking module (0:42)
  [████████░░░░░░░░░░░░] 12/30  [12/30] Compiling URLSession+Retry.swift
```

- The first line is a plain-English description of what the command is doing. It updates every few seconds (see `status_interval`).
- The second line shows a progress bar, when the output contains progress such as `45%`, `[12/30]` or `3 of 10`. After it comes the last line of output.

When the command finishes, the status is cleared and `pe` explains the full output. Press Ctrl-C to stop both.

The status is only shown when stderr is a terminal, so it never ends up in files or pipes.

## Interactive mode

Start a conversation with `-i` and an optional goal:

```sh
pe -i "free up some disk space"
```

`pe` talks with you in plain English. When it needs to, it proposes a shell command. **Every command is shown to you and runs only if you approve it.** There is no auto-approve mode.

```
> how big is my Downloads folder?

  Measure the total size of the Downloads folder.
  $ du -sh ~/Downloads
  Run this command? [y/N, or say what to do instead] y
 12G	/Users/you/Downloads
✓ done

Your Downloads folder uses 12 GB.
```

At the approval prompt you can:

- Type `y` to run the command.
- Press Enter or type `n` to decline it.
- Type anything else to decline and tell `pe` what to do instead, for example `use the Desktop folder`.

You don't have to run anything. You can also just ask questions about a tool or command. The conversation keeps its history until you type `exit` or press Ctrl-D. Ctrl-C stops a running command, and quits `pe` when no command is running.

You can also pipe in context:

```sh
cat crash.log | pe -i "help me fix this"
```

Commands run in your shell (`$SHELL -c`), in the current folder, with no keyboard input. Commands that need an editor or a password prompt won't work.

## Install

You need:

- macOS 26 (Tahoe) or later.
- Xcode 26 or later to build.
- For the default Apple model: a Mac that supports Apple Intelligence (Apple silicon), with Apple Intelligence turned on in **System Settings > Apple Intelligence & Siri**.

```sh
git clone https://github.com/jaderfeijo/plain-english.git
cd plain-english
make install
```

This installs `pe` to `/usr/local/bin`. Use `make install PREFIX=~/.local` to install somewhere else.

## Configuration

`pe` reads two optional files, in this order:

1. `~/.perc` in your home folder.
2. `./.perc` in the current folder.

A value in the current folder's file overrides the same value from your home folder's file. Each line is `key = value`. Lines that start with `#` are comments. [`.perc.example`](.perc.example) is a template with every setting:

```sh
cp .perc.example ~/.perc
```

> [!WARNING]
> **A `.perc` file in a folder controls where your data goes.**
>
> A `.perc` in the folder where you run `pe` can set `base_url` (the server `pe` talks to) and `api_key_env` (which environment variable holds your key). If you run `pe` inside a repo you cloned from someone else, and that repo contains a `.perc`, `pe` could send these to *their* server:
>
> - your API key,
> - everything you pipe into `pe`,
> - in `pe -i`, the output of every command you approve.
>
> Before you run `pe` in a folder you don't trust, check for a `.perc` file (`cat .perc`). Keep `provider`, `base_url` and key settings in `~/.perc` only.

| Key | Meaning |
| --- | --- |
| `provider` | `apple` (default), `openai`, or `anthropic`. |
| `model` | The model name. Required for `openai`. The default for `anthropic` is `claude-opus-5-5`. |
| `base_url` | The API address. Use this for OpenAI-compatible servers such as Ollama, LM Studio, or OpenRouter. |
| `api_key_env` | The name of the environment variable that holds the API key. The default is `OPENAI_API_KEY` or `ANTHROPIC_API_KEY`. |
| `api_key` | The key itself. Prefer `api_key_env`, so the key is not stored in a file. |
| `max_input_chars` | How much piped input to send before `pe` condenses it. |
| `status_interval` | Seconds between plain-English status updates while a piped command runs. `0` turns them off. The default is `5` for `apple` and `15` for the others, because each update is a paid request. |

### Examples

Claude:

```ini
provider = anthropic
model = claude-opus-5-5
```

OpenAI:

```ini
provider = openai
model = gpt-5
```

Ollama, running locally (no key needed):

```ini
provider = openai
base_url = http://localhost:11434/v1
model = llama3.2
```

Only the `apple` provider keeps everything on your Mac. With the other providers, the piped text, your messages, and the output of approved commands are sent to that provider.

See the warning above about `.perc` files in folders you don't trust.

## Long input

The Apple on-device model is small. Its context window holds only a few thousand tokens, which is about 8,000 characters of input. Hosted models take much more. When the input is longer than the model can take, `pe` condenses it in two steps:

1. **It collapses repeated lines.** Lines that differ only in numbers, hashes or IDs are shown once, with a count. Logs often shrink to a few lines this way, and it's instant.
2. **If the input still doesn't fit, the model summarises it in parts.** These are always kept word for word:
   - lines that look like problems (errors, warnings, failures, timeouts and similar),
   - the end of the output, where the result usually is.

   A progress bar shows which part is being summarised. On the on-device model each part takes a few seconds, so about 80 KB of varied output takes roughly a minute. Above 16 parts, the middle parts are skipped, but their problem lines are still kept.

In interactive mode, a conversation that gets too long for the on-device model is reset, and your original goal is kept.

Filtering first is still faster:

```sh
journalctl -u myservice | tail -n 200 | pe
```

The on-device model also plans commands less reliably than the larger hosted models. Approving each command is your safeguard.

ANSI colour codes are removed from input before it reaches the model. Set `NO_COLOR=1` to turn off colour in `pe`'s own output.

## Development

All project tasks use `make`:

| Command | What it does |
| --- | --- |
| `make` / `make build` | Build a debug binary at `.build/debug/pe`. |
| `make release` | Build an optimised binary at `.build/release/pe`. |
| `make run ARGS="..."` | Build and run the debug binary, for example `make run ARGS="-i 'list my files'"`. |
| `make install` | Build a release and install it to `$(PREFIX)/bin` (default `/usr/local/bin`). |
| `make uninstall` | Remove the installed binary. |
| `make dist` | Package the release binary as `dist/pe-<version>-macos-arm64.tar.gz` and print its SHA-256. |
| `make clean` | Remove all build output. |
| `make help` | List the targets. |

Exit codes: `0` success, `1` model, configuration, or API error, `2` usage error (no piped input, or an unknown option), `130` interrupted.

## License

MIT. See [LICENSE](LICENSE).
