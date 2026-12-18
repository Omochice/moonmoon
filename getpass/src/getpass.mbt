///|
/// Why `read_secret` returned no secret.
/// Its `Show` text is a message meant for the user.
pub suberror GetpassError {
  /// The user pressed the terminal's intr key, usually Ctrl-C.
  Cancelled
  /// More than 4096 bytes were typed.
  TooLong
  /// The typed or piped input is not UTF-8.
  InvalidUtf8
  /// The terminal or stdin could not be set up, read, or written; the payload
  /// describes the failure for the user.
  ReadFailed(String)
}

///|
pub impl Show for GetpassError with fn output(self, logger) {
  match self {
    Cancelled => logger.write_string("cancelled")
    TooLong =>
      logger.write_string("the input is longer than \{MAX_SECRET_BYTES} bytes")
    InvalidUtf8 => logger.write_string("the input is not valid UTF-8")
    ReadFailed(detail) => logger.write_string(detail)
  }
}

///|
pub extend GetpassError with Show::{to_string, output}

///|
extern "C" fn ffi_is_terminal() -> Bool = "omochice_getpass_is_terminal"

///|
/// C switches the mode of `STDIN_FILENO` or `GetStdHandle(STD_INPUT_HANDLE)`
/// rather than of `@stdio.stdin.fd()`, because both name the same standard
/// input, and taking the latter, an `Int32` on Unix but an opaque `HANDLE` on
/// Windows, would only add a per-platform C signature.
#borrow(keys)
extern "C" fn ffi_enter_raw_mode(keys : FixedArray[Int32]) -> Bool = "omochice_getpass_enter_raw_mode"

///|
extern "C" fn ffi_restore_mode() = "omochice_getpass_restore_mode"

///|
extern "C" fn ffi_open_terminal() -> Bool = "omochice_getpass_open_output"

///|
/// The write blocks rather than going through the event loop, because a prompt
/// and its asterisks are far too few bytes to fill a terminal's output queue.
/// moonbitlang/async also offers no public way to wrap a Windows console handle.
#borrow(text)
extern "C" fn ffi_write_terminal(text : Bytes) -> Bool = "omochice_getpass_write_output"

///|
extern "C" fn ffi_close_terminal() = "omochice_getpass_close_output"

///|
/// The input and output `read_secret` works with, passed in rather than called
/// directly so that tests can check the terminal is restored on every path
/// without a terminal.
priv struct Console {
  lock : @async.Mutex
  is_terminal : () -> Bool
  read_piped : async () -> Bytes
  enter_raw_mode : (FixedArray[Int32]) -> Bool
  restore_mode : () -> Unit
  read_key : async () -> Byte?
  open_terminal : () -> Bool
  write_terminal : (Bytes) -> Bool
  close_terminal : () -> Unit
  write_stderr : async (String) -> Unit
}

///|
let stdio_console : Console = {
  lock: @async.Mutex(),
  is_terminal: ffi_is_terminal,
  read_piped: () => @stdio.stdin.read_all().binary(),
  enter_raw_mode: ffi_enter_raw_mode,
  restore_mode: ffi_restore_mode,
  read_key: read_stdin_key,
  open_terminal: ffi_open_terminal,
  write_terminal: ffi_write_terminal,
  close_terminal: ffi_close_terminal,
  write_stderr: text => @stdio.stderr.write(text),
}

///|
/// Reads one byte at a time, so that the bytes typed after Enter stay in the
/// terminal, where restoring its mode discards them, rather than in the buffer
/// of `@stdio.stdin`, where a later read would find them.
async fn read_stdin_key() -> Byte? {
  let key = FixedArray::make(1, b'\x00')
  match @stdio.stdin.read(key) {
    0 => None
    _ => Some(key[0])
  }
}

///|
/// Only one line ending is removed, because `echo` adds exactly one and any
/// before it belongs to the piped secret.
fn without_line_ending(text : String) -> String {
  if text.strip_suffix("\r\n") is Some(rest) {
    rest.to_owned()
  } else if text.strip_suffix("\n") is Some(rest) {
    rest.to_owned()
  } else {
    text
  }
}

///|
async fn Console::read_secret(
  self : Console,
  prompt : String,
  asterisks~ : Bool = true,
) -> String raise GetpassError {
  // Other tasks run while a prompt waits for a key, and a second prompt would
  // overwrite the saved terminal mode and read stdin while the first still is.
  self.lock.acquire()
  defer self.lock.release()
  guard (self.is_terminal)() else {
    let piped = (self.read_piped)() catch {
      _ => raise ReadFailed("could not read from stdin")
    }
    return without_line_ending(decode_secret(piped))
  }
  let codes = FixedArray::make(4, -1)
  guard (self.enter_raw_mode)(codes) else {
    raise ReadFailed("could not read from the terminal")
  }
  defer (self.restore_mode)()
  // The prompt goes to the terminal itself so that `app 2>log` still shows it.
  // Stdin can be a terminal that is not the controlling one, for example in a
  // process started by `setsid`, and stderr is the best remaining guess there.
  let on_terminal = (self.open_terminal)()
  defer (if on_terminal { (self.close_terminal)() })
  let write = async fn(text : String) raise GetpassError {
    if on_terminal {
      guard (self.write_terminal)(@utf8.encode(text)) else {
        raise ReadFailed("could not write the prompt")
      }
    } else {
      (self.write_stderr)(text) catch {
        _ => raise ReadFailed("could not write the prompt")
      }
    }
  }
  write(prompt)
  // A cancelled or failed prompt ends its line as well, so whatever the caller
  // prints next does not run on after the asterisks.
  // It is deferred and protected so that the line also ends when the caller
  // cancels the task during a read.
  // A failure to end it is ignored because the secret, or the error that ended
  // the prompt, matters more to the caller.
  defer (@async.protect_from_cancel(() => write("\n")) catch { _ => () })
  let echo = if asterisks { write } else { _ => () }
  edit_line(Keys::from_codes(codes), self.read_key, echo)
}

///|
/// Reads a secret without it ever appearing on screen or in an argument list.
/// On a terminal it prints `prompt` to the terminal itself, or to stderr when
/// the process has no controlling terminal, and reads one line, showing each
/// character as `*`.
/// With `asterisks=false` nothing is shown while typing, which also hides the
/// length of the secret.
/// The terminal's erase, kill, intr and eof keys edit, clear, cancel and
/// submit the line.
/// Other tasks keep running while it waits for a key, and cancelling the task
/// that called it restores the terminal.
/// Otherwise it reads all of stdin, dropping one trailing `\n` or `\r\n`, so
/// `echo "$KEY" | ...` works.
///
/// # Raises
/// - `Cancelled` when the user presses the intr key, which a caller usually
///   treats as a request to stop rather than as a failure.
/// - `TooLong` when more than 4096 bytes are typed.
///   Piped input has no limit.
/// - `InvalidUtf8` when the typed or piped input is not UTF-8.
/// - `ReadFailed` when the terminal or stdin cannot be set up, read, or written.
pub async fn read_secret(
  prompt : String,
  asterisks? : Bool,
) -> String raise GetpassError {
  stdio_console.read_secret(prompt, asterisks?)
}
