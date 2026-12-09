# plain-english

Pipe any command's output into `plain-english` and get it explained in plain English.

It runs on Apple's on-device Foundation Model (Apple Intelligence), so nothing you pipe in leaves your Mac. There are no API keys and no network calls.

```sh
$ swift build 2>&1 | plain-english
The build failed because the compiler can't find a type called "Foo" in main.swift, line 12.
This usually means the type isn't defined, or the file that defines it isn't part of the target.
Check the spelling, then make sure the file declaring Foo is included in the build.
```

## Ask a specific question

Anything after the command is treated as a question about the input:

```sh
git diff | plain-english "what changed, and is anything risky?"
kubectl get pods | plain-english why is one of these restarting
cat crash.log | plain-english "what should I try first?"
```

Tip: most tools write errors to stderr. Add `2>&1` to pipe those in too.

## Requirements

- A Mac that supports Apple Intelligence (Apple silicon).
- macOS 26 (Tahoe) or later.
- Apple Intelligence turned on in **System Settings > Apple Intelligence & Siri**.
- Xcode 26 or later to build.

If the model isn't available, `plain-english` tells you why and exits with a non-zero status.

## Install

```sh
git clone https://github.com/jaderfeijo/plain-english.git
cd plain-english
swift build -c release
sudo install .build/release/plain-english /usr/local/bin/
```

## Usage

```
<command> | plain-english [question]

  -h, --help      Show help.
  -v, --version   Show the version.
```

The explanation streams to stdout as it's generated. Errors go to stderr.

Exit codes: `0` success, `1` model or generation error, `2` usage error (no piped input, unknown option).

## Limits

The on-device model has a small context window (a few thousand tokens). When the input is too long, `plain-english` keeps the beginning and the end and drops the middle, since that's usually where the command and the result are. For long logs, filter first:

```sh
journalctl -u myservice | tail -n 200 | plain-english
```

ANSI colour codes are stripped from the input before it's sent to the model.

## License

MIT. See [LICENSE](LICENSE).
