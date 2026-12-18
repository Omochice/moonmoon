///|
/// A caller prints the error to the user as is, so the text must carry nothing but the message.
test "the error is shown as its message alone" {
  let error : GetpassError = Message("could not read from the terminal")
  assert_eq(error.to_string(), "could not read from the terminal")
  assert_eq("\{error}", "could not read from the terminal")
}

///|
/// A console that records what `read_secret` does to it, so a test can check
/// the order of entering raw mode, writing, and restoring.
fn fake_console(
  log : Array[String],
  terminal~ : Bool = true,
  piped~ : Result[String, Error] = Ok("piped"),
  raw~ : Bool = true,
  keys~ : Bytes = b"",
  config~ : FixedArray[Int32] = [127, 21, 3, 4],
  write_fails~ : Bool = false,
) -> Console {
  let mut next = 0
  {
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
    read_byte: () => {
      next += 1
      if next <= keys.length() {
        keys[next - 1].to_int()
      } else {
        -1
      }
    },
    write: text => {
      if write_fails {
        fail("the terminal is gone")
      }
      log.push("write \{text.escape()}")
    },
  }
}

///|
async test "a piped secret is read whole without touching the terminal" {
  let log = []
  let secret = fake_console(log, terminal=false, piped=Ok("a\nb")).read_secret(
    "Password: ",
  )
  assert_eq(secret, "a\nb")
  assert_eq(log, ["read piped"])
}

///|
async test "a failed piped read is reported as such" {
  let log = []
  let message = fake_console(log, terminal=false, piped=Err(Failure("closed"))).read_secret(
    "Password: ",
  ) catch {
    error => "\{error}"
  }
  assert_eq(message, "could not read from stdin")
}

///|
async test "a submitted secret is masked and the terminal restored last" {
  let log = []
  let secret = fake_console(log, keys=b"ab\r").read_secret("Password: ")
  assert_eq(secret, "ab")
  assert_eq(log, [
    "enter raw mode", "write \"Password: \"", "write \"*\"", "write \"*\"", "write \"\\n\"",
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
  let message = fake_console(log, keys=b"a\x03").read_secret("Password: ") catch {
    error => "\{error}"
  }
  assert_eq(message, "cancelled")
  assert_eq(log, [
    "enter raw mode", "write \"Password: \"", "write \"*\"", "write \"\\n\"", "restore mode",
  ])
}

///|
async test "a failed write still restores the terminal" {
  let log = []
  let message = fake_console(log, keys=b"a\r", write_fails=true).read_secret(
    "Password: ",
  ) catch {
    error => "\{error}"
  }
  assert_true(message.contains("the terminal is gone"))
  assert_eq(log, ["enter raw mode", "restore mode"])
}

///|
async test "a terminal that cannot enter raw mode is neither prompted nor restored" {
  let log = []
  let message = fake_console(log, raw=false).read_secret("Password: ") catch {
    error => "\{error}"
  }
  assert_eq(message, "could not read from the terminal")
  assert_eq(log, ["enter raw mode"])
}
