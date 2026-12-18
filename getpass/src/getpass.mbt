///|
/// A secret that could not be read from the terminal or stdin; the message is
/// shown to the user as is.
pub suberror GetpassError {
  Message(String)
}

///|
pub impl Show for GetpassError with fn output(self, logger) {
  match self {
    Message(message) => logger.write_string(message)
  }
}

///|
pub extend GetpassError with Show::{to_string, output}

///|
extern "C" fn ffi_is_terminal() -> Bool = "omochice_getpass_is_terminal"

///|
#borrow(keys)
extern "C" fn ffi_enter_raw_mode(keys : FixedArray[Int32]) -> Bool = "omochice_getpass_enter_raw_mode"

///|
extern "C" fn ffi_read_byte() -> Int32 = "omochice_getpass_read_byte"

///|
extern "C" fn ffi_restore_mode() = "omochice_getpass_restore_mode"

///|
/// The input and output `read_secret` works with, passed in rather than called
/// directly so that tests can check the terminal is restored on every path
/// without a terminal.
priv struct Console {
  is_terminal : () -> Bool
  read_piped : async () -> String
  enter_raw_mode : (FixedArray[Int32]) -> Bool
  restore_mode : () -> Unit
  read_byte : () -> Int32
  write : async (String) -> Unit
}

///|
let stdio_console : Console = {
  is_terminal: ffi_is_terminal,
  read_piped: () => @stdio.stdin.read_all().text(),
  enter_raw_mode: ffi_enter_raw_mode,
  restore_mode: ffi_restore_mode,
  read_byte: ffi_read_byte,
  write: text => @stdio.stderr.write(text),
}

///|
async fn Console::read_secret(self : Console, prompt : String) -> String {
  guard (self.is_terminal)() else {
    return (self.read_piped)() catch {
      _ => raise Message("could not read from stdin")
    }
  }
  let codes = FixedArray::make(4, -1)
  guard (self.enter_raw_mode)(codes) else {
    raise Message("could not read from the terminal")
  }
  defer (self.restore_mode)()
  (self.write)(prompt)
  let keys = Keys::from_codes(codes)
  let secret = Ok(edit_line(keys, self.read_byte, self.write)) catch {
    error => Err(error)
  }
  // A cancelled or failed prompt ends its line as well, so whatever the caller
  // prints next does not run on after the asterisks.
  (self.write)("\n")
  secret.unwrap_or_error()
}

///|
/// Reads a secret without it ever appearing on screen or in an argument list.
/// On a terminal it prints `prompt` to stderr and reads one line, showing each
/// character as `*`.
/// The terminal's erase, kill, intr and eof keys edit, clear, cancel and
/// submit the line.
/// Otherwise it reads all of stdin so `printf '%s' "$KEY" | ...` works.
///
/// # Raises
/// `GetpassError` when the input cannot be read, is cancelled, is longer than 4096
/// bytes, or is not UTF-8.
pub async fn read_secret(prompt : String) -> String {
  stdio_console.read_secret(prompt)
}
