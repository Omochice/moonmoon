# Omochice/getpass

`read_secret` reads a secret, such as a password or an API key, so that it never appears on screen or in an argument list.

On a terminal it prints the prompt to stderr and reads one line, showing each typed character as `*` instead of the character itself.
The terminal's own editing keys, as `stty -a` lists them, work while typing.
The erase key (Backspace) removes the last character, the kill key (usually Ctrl-U) removes the whole line, and the intr key (usually Ctrl-C) cancels the prompt with an error.
When stdin is not a terminal it reads all of stdin instead, so `printf '%s' "$KEY" | my-app login` works in a script.
The package supports only the native target, so a consumer has to build for it as well.

## Usage

The test below asks for a password and reports its length.
It is skipped by `moon test` because it would wait for input, but `moon check` still compiles it.

```mbt check
///|
#skip("waits for input on stdin")
async test "a secret is read from the terminal" {
  let secret = @getpass.read_secret("Password: ") catch {
    error => {
      println("could not read the password: \{error}")
      return
    }
  }
  println("read a secret of \{secret.length()} characters")
}
```
