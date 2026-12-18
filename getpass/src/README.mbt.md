# Omochice/getpass

`read_secret` reads a secret, such as a password or an API key, so that it never appears on screen or in an argument list.

On a terminal it prints the prompt and reads one line, showing each typed character as `*` instead of the character itself.
The prompt and the asterisks go to the controlling terminal rather than to stderr, so they stay visible when stderr is redirected, as in `my-app login 2>log`.
A process whose stdin is a terminal but that has no controlling terminal, such as one started by `setsid`, gets them on stderr instead.
The terminal's own editing keys, as `stty -a` lists them, work while typing.
The erase key (Backspace) removes the last character, the kill key (usually Ctrl-U) removes the whole line, and the intr key (usually Ctrl-C) cancels the prompt.
Passing `asterisks=false` shows nothing at all while typing, so that not even the length of the secret is visible.
When stdin is not a terminal it reads all of stdin instead, so `echo "$KEY" | my-app login` works in a script.
One trailing line ending, `\n` or `\r\n`, is dropped from piped input because `echo` and most editors add it; any other line break is kept as part of the secret.
The package supports only the native target, so a consumer has to build for it as well.

## Errors

`read_secret` raises a `GetpassError`, whose variant tells the caller what happened and whose text is a message for the user.

- `Cancelled` means the user pressed the intr key to stop.
- `TooLong` means more than 4096 bytes were typed; piped input has no limit.
- `InvalidUtf8` means the typed or piped input is not UTF-8.
- `ReadFailed` means the terminal or stdin could not be set up, read, or written.

Ctrl-C at the prompt does not raise `SIGINT`, so the library reports it as `Cancelled` and leaves the reaction to the application.
A command-line tool usually exits quietly with status 130, as a shell does for a command stopped by Ctrl-C, instead of printing an error.

## Usage

The test below asks for a password and reports its length, and stops without a message when the user cancels.
It is skipped by `moon test` because it would wait for input, but `moon check` still compiles it.

```mbt check
///|
#skip("waits for input on stdin")
async test "a secret is read from the terminal" {
  let secret = @getpass.read_secret("Password: ") catch {
    Cancelled => return
    error => {
      println("could not read the password: \{error}")
      return
    }
  }
  println("read a secret of \{secret.length()} characters")
}
```
