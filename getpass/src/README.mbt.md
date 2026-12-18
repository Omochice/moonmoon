# Omochice/getpass

`read_secret` reads a password or an API key without showing it on screen.

## Behavior

On a terminal, it reads one line.

- Each typed character is shown as `*`, or nothing at all with `asterisks=false`, which also hides the length.
- The terminal's editing keys from `stty -a` work, such as Backspace, Ctrl-U and Ctrl-C.
- The prompt goes to the terminal itself, so it stays visible with `2>log`.

When stdin is not a terminal, it reads all of stdin, so `echo "$KEY" | my-app login` works.
One trailing `\n` or `\r\n` is dropped.

Only the native target is supported.

## Errors

`read_secret` raises a `GetpassError`, whose text is a message for the user.

- `Cancelled`: the user pressed Ctrl-C.
- `TooLong`: more than 4096 bytes were typed.
- `InvalidUtf8`: the input is not UTF-8.
- `ReadFailed`: the terminal or stdin could not be used.

Ctrl-C does not raise `SIGINT`, so a command-line tool usually exits quietly with status 130 on `Cancelled`, as a shell does.

## Usage

The example below stops quietly when the user cancels.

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
