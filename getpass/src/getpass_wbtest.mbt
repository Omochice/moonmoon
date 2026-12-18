///|
/// A caller prints the error to the user as is, so the text must carry nothing but the message.
test "each error is shown as a message for the user" {
  let cancelled : GetpassError = Cancelled
  assert_eq(cancelled.to_string(), "cancelled")
  assert_eq("\{cancelled}", "cancelled")
  let too_long : GetpassError = TooLong
  assert_eq(too_long.to_string(), "the input is longer than 4096 bytes")
  let invalid : GetpassError = InvalidUtf8
  assert_eq(invalid.to_string(), "the input is not valid UTF-8")
  let failed : GetpassError = ReadFailed("could not read from stdin")
  assert_eq(failed.to_string(), "could not read from stdin")
}

///|
async fn error_of(
  read : async () -> String raise GetpassError,
) -> GetpassError? {
  try read() catch {
    error => Some(error)
  } noraise {
    _ => None
  }
}

///|
/// A console that records what `read_secret` does to it, so a test can check
/// the order of entering raw mode, opening, writing, closing, and restoring.
fn fake_console(
  log : Array[String],
  terminal~ : Bool = true,
  piped~ : Result[Bytes, Error] = Ok(b"piped"),
  raw~ : Bool = true,
  keys~ : Bytes = b"",
  config~ : FixedArray[Int32] = [127, 21, 3, 4],
  opens~ : Bool = true,
  write_fails~ : Bool = false,
  read_delay~ : Int32 = 0,
) -> Console {
  let mut next = 0
  {
    lock: @async.Mutex(),
    is_terminal: () => terminal,
    read_piped: () => {
      log.push("read piped")
      piped.unwrap_or_error()
    },
    enter_raw_mode: codes => {
      log.push("enter raw mode")
      config.blit_to(codes, len=4)
      raw
    },
    restore_mode: () => log.push("restore mode"),
    read_key: () => {
      if read_delay > 0 {
        @async.sleep(read_delay)
      }
      next += 1
      if next <= keys.length() {
        Some(keys[next - 1])
      } else {
        None
      }
    },
    open_terminal: () => {
      log.push("open terminal")
      opens
    },
    write_terminal: text => {
      if write_fails {
        return false
      }
      let decoded = @utf8.decode(text) catch { _ => "not UTF-8" }
      log.push("terminal \{decoded.escape()}")
      true
    },
    close_terminal: () => log.push("close terminal"),
    write_stderr: text => {
      if write_fails {
        fail("stderr is gone")
      }
      log.push("stderr \{text.escape()}")
    },
  }
}

///|
async test "a piped secret is read whole without touching the terminal" {
  let log = []
  let secret = fake_console(log, terminal=false, piped=Ok(b"a\nb")).read_secret(
    "Password: ",
  )
  assert_eq(secret, "a\nb")
  assert_eq(log, ["read piped"])
}

///|
async fn piped(input : Bytes) -> String raise GetpassError {
  fake_console([], terminal=false, piped=Ok(input)).read_secret("Password: ")
}

///|
/// `echo "$KEY" | app` ends the input with the newline `echo` adds, which is
/// never part of the key.
async test "a piped secret loses one trailing line ending" {
  assert_eq(piped(b"KEY\n"), "KEY")
  assert_eq(piped(b"KEY\r\n"), "KEY")
  assert_eq(piped(b"\n"), "")
  assert_eq(piped(b"\r\n"), "")
}

///|
async test "only the last line ending of a piped secret is removed" {
  assert_eq(piped(b"KEY\n\n"), "KEY\n")
  assert_eq(piped(b"KEY\r\n\r\n"), "KEY\r\n")
  assert_eq(piped(b"KEY\n\r\n"), "KEY\n")
}

///|
async test "a piped secret without a trailing line feed is kept as is" {
  assert_eq(piped(b"KEY"), "KEY")
  assert_eq(piped(b"KEY\r"), "KEY\r")
  assert_eq(piped(b"KEY\n "), "KEY\n ")
  assert_eq(piped(b"\r"), "\r")
  assert_eq(piped(b""), "")
}

///|
async test "a failed piped read is reported as such" {
  let console = fake_console([], terminal=false, piped=Err(Failure("closed")))
  let error = error_of(() => console.read_secret("Password: "))
  assert_true(error is Some(ReadFailed("could not read from stdin")))
}

///|
async test "a piped secret that is not UTF-8 is reported as such" {
  let console = fake_console([], terminal=false, piped=Ok(b"a\xff"))
  let error = error_of(() => console.read_secret("Password: "))
  assert_true(error is Some(InvalidUtf8))
}

///|
async test "a submitted secret is masked on the terminal and the terminal restored last" {
  let log = []
  let secret = fake_console(log, keys=b"ab\r").read_secret("Password: ")
  assert_eq(secret, "ab")
  assert_eq(log, [
    "enter raw mode", "open terminal", "terminal \"Password: \"", "terminal \"*\"",
    "terminal \"*\"", "terminal \"\\n\"", "close terminal", "restore mode",
  ])
}

///|
/// Erasing must stay silent as well, because there is no asterisk on screen
/// for `\b \b` to remove and it would eat into the prompt instead.
async test "without asterisks, typing and erasing show nothing" {
  let log = []
  let secret = fake_console(log, keys=b"abc\x7fd\x15ef\x7f\r").read_secret(
    "Password: ",
    asterisks=false,
  )
  assert_eq(secret, "e")
  assert_eq(log, [
    "enter raw mode", "open terminal", "terminal \"Password: \"", "terminal \"\\n\"",
    "close terminal", "restore mode",
  ])
}

///|
async test "asterisks are shown when asked for" {
  let log = []
  let secret = fake_console(log, keys=b"a\x7fb\r").read_secret(
    "Password: ",
    asterisks=true,
  )
  assert_eq(secret, "b")
  assert_eq(log[3:6].to_owned(), [
    "terminal \"*\"", "terminal \"\\b \\b\"", "terminal \"*\"",
  ])
}

///|
async test "the prompt reaches the terminal as UTF-8" {
  let log = []
  ignore(fake_console(log, keys=b"\r").read_secret("パスワード: "))
  assert_eq(log[2], "terminal \"パスワード: \"")
}

///|
async test "without a terminal to open, the prompt goes to stderr" {
  let log = []
  let secret = fake_console(log, keys=b"a\r", opens=false).read_secret(
    "Password: ",
  )
  assert_eq(secret, "a")
  assert_eq(log, [
    "enter raw mode", "open terminal", "stderr \"Password: \"", "stderr \"*\"", "stderr \"\\n\"",
    "restore mode",
  ])
}

///|
async test "the editing keys come from the terminal configuration" {
  let log = []
  let secret = fake_console(log, keys=b"ab#c\r", config=[35, -1, -1, -1]).read_secret(
    "Password: ",
  )
  assert_eq(secret, "ac")
}

///|
async test "a cancelled prompt ends its line and restores the terminal" {
  let log = []
  let console = fake_console(log, keys=b"a\x03")
  let error = error_of(() => console.read_secret("Password: "))
  assert_true(error is Some(Cancelled))
  assert_eq(log, [
    "enter raw mode", "open terminal", "terminal \"Password: \"", "terminal \"*\"",
    "terminal \"\\n\"", "close terminal", "restore mode",
  ])
}

///|
async test "a failed write to the terminal still closes and restores it" {
  let log = []
  let console = fake_console(log, keys=b"a\r", write_fails=true)
  let error = error_of(() => console.read_secret("Password: "))
  assert_true(error is Some(ReadFailed("could not write the prompt")))
  assert_eq(log, [
    "enter raw mode", "open terminal", "close terminal", "restore mode",
  ])
}

///|
async test "a failed write to stderr still restores the terminal" {
  let log = []
  let console = fake_console(log, keys=b"a\r", opens=false, write_fails=true)
  let error = error_of(() => console.read_secret("Password: "))
  assert_true(error is Some(ReadFailed("could not write the prompt")))
  assert_eq(log, ["enter raw mode", "open terminal", "restore mode"])
}

///|
async test "a terminal that cannot enter raw mode is neither opened, prompted nor restored" {
  let log = []
  let console = fake_console(log, raw=false)
  let error = error_of(() => console.read_secret("Password: "))
  assert_true(error is Some(ReadFailed("could not read from the terminal")))
  assert_eq(log, ["enter raw mode"])
}

///|
/// An application may give up on the prompt, for example with a timeout, while
/// the read is still waiting for a key.
async test "a prompt cancelled while waiting for a key ends its line and restores the terminal" {
  let log = []
  let console = fake_console(log, read_delay=1000)
  let secret = @async.with_timeout_opt(10, () => {
    console.read_secret("Password: ")
  })
  assert_eq(secret, None)
  assert_eq(log, [
    "enter raw mode", "open terminal", "terminal \"Password: \"", "terminal \"\\n\"",
    "close terminal", "restore mode",
  ])
}

///|
async test "a prompt on stderr cancelled while waiting for a key ends its line and restores the terminal" {
  let log = []
  let console = fake_console(log, opens=false, read_delay=1000)
  let secret = @async.with_timeout_opt(10, () => {
    console.read_secret("Password: ")
  })
  assert_eq(secret, None)
  assert_eq(log, [
    "enter raw mode", "open terminal", "stderr \"Password: \"", "stderr \"\\n\"",
    "restore mode",
  ])
}

///|
async test "a failure to end the line does not hide the secret" {
  let log = []
  let mut writes = 0
  let console = {
    ..fake_console(log, keys=b"a\r"),
    write_terminal: _ => {
      writes += 1
      writes < 3
    },
  }
  assert_eq(console.read_secret("Password: "), "a")
  assert_eq(writes, 3)
}

///|
/// Other tasks run while a prompt waits for a key, so one of them may ask for
/// another secret, and both cannot own the terminal and stdin at once.
async test "concurrent prompts take turns" {
  let log = []
  let console = fake_console(log, keys=b"a\rb\r", read_delay=1)
  let secrets = []
  @async.with_task_group(group => {
    group.spawn_bg(() => secrets.push(console.read_secret("First: ")))
    group.spawn_bg(() => secrets.push(console.read_secret("Second: ")))
  })
  assert_eq(secrets, ["a", "b"])
  assert_eq(log, [
    "enter raw mode", "open terminal", "terminal \"First: \"", "terminal \"*\"",
    "terminal \"\\n\"", "close terminal", "restore mode", "enter raw mode", "open terminal",
    "terminal \"Second: \"", "terminal \"*\"", "terminal \"\\n\"", "close terminal",
    "restore mode",
  ])
}
