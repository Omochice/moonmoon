///|
const MAX_SECRET_BYTES : Int32 = 4096

///|
const ERASE_ONE : String = "\b \b"

///|
priv enum Input {
  Key(Byte)
  EndOfInput
  Unreadable
}

///|
/// Decodes the result of `omochice_getpass_read_byte`: a byte, -1 at the end of
/// input, or -2 when the read failed.
fn Input::from_code(code : Int32) -> Input {
  match code {
    0..<=255 => Key(code.to_byte())
    -1 => EndOfInput
    _ => Unreadable
  }
}

///|
/// The editing keys the terminal is configured with, as `stty` shows them.
/// `None` marks a key the terminal has disabled.
priv struct Keys {
  erase : Byte?
  kill : Byte?
  interrupt : Byte?
  end_of_file : Byte?
}

///|
/// Decodes the codes `omochice_getpass_enter_raw_mode` fills in, in the order erase,
/// kill, interrupt, end of file, where -1 marks a disabled key.
fn Keys::from_codes(codes : FixedArray[Int32]) -> Keys {
  fn key(code : Int32) -> Byte? {
    match code {
      0..<=255 => Some(code.to_byte())
      _ => None
    }
  }

  {
    erase: key(codes[0]),
    kill: key(codes[1]),
    interrupt: key(codes[2]),
    end_of_file: key(codes[3]),
  }
}

///|
priv enum Step {
  /// The line stays open and the text is written to the screen.
  Echo(String)
  Submit
  Fail(GetpassError)
}

///|
priv enum Escape {
  Outside
  AfterEsc
  InCsi
}

///|
/// The line typed so far, edited one key at a time.
/// Reading and echoing are left to the caller so that editing can be tested
/// without a terminal.
priv struct LineEditor {
  keys : Keys
  bytes : Array[Byte]
  mut escape : Escape
}

///|
fn LineEditor::new(keys : Keys) -> LineEditor {
  { keys, bytes: [], escape: Outside, }
}

///|
fn LineEditor::step(self : LineEditor, input : Input) -> Step {
  match input {
    EndOfInput => Submit
    Unreadable => Fail(ReadFailed("could not read from the terminal"))
    Key(key) =>
      match self.escape {
        // Only CSI sequences carry parameters; any other escape, such as
        // Alt+key, is two bytes long.
        AfterEsc => {
          self.escape = if key == b'[' { InCsi } else { Outside }
          Echo("")
        }
        InCsi => {
          if key is (b'\x40'..<=b'\x7e') {
            self.escape = Outside
          }
          Echo("")
        }
        Outside => self.press(key)
      }
  }
}

///|
fn LineEditor::press(self : LineEditor, key : Byte) -> Step {
  let key_is = (configured : Byte?) => configured is Some(k) && k == key
  match key {
    b'\r' | b'\n' => Submit
    _ if key_is(self.keys.interrupt) => Fail(Cancelled)
    _ if key_is(self.keys.end_of_file) => Submit
    // Both bytes erase whatever the terminal's erase key is, because terminals
    // disagree on which one Backspace sends, and neither belongs in a secret.
    b'\x7f' | b'\x08' => self.erase_one()
    _ if key_is(self.keys.erase) => self.erase_one()
    _ if key_is(self.keys.kill) => {
      let erased = StringBuilder()
      while self.erase() {
        erased.write_string(ERASE_ONE)
      }
      Echo(erased.to_string())
    }
    b'\x1b' => {
      self.escape = AfterEsc
      Echo("")
    }
    b'\x00'..<b'\x20' => Echo("")
    _ if self.bytes.length() == MAX_SECRET_BYTES => Fail(TooLong)
    _ => {
      self.bytes.push(key)
      Echo(if is_continuation(key) { "" } else { "*" })
    }
  }
}

///|
fn LineEditor::erase_one(self : LineEditor) -> Step {
  Echo(if self.erase() { ERASE_ONE } else { "" })
}

///|
/// Removes the last character and reports whether it had drawn an asterisk.
/// Stray continuation bytes drew none, so erasing only those reports false.
fn LineEditor::erase(self : LineEditor) -> Bool {
  while self.bytes.pop() is Some(byte) {
    if !is_continuation(byte) {
      return true
    }
  }
  false
}

///|
fn LineEditor::secret(self : LineEditor) -> String raise GetpassError {
  decode_secret(Bytes::from_array(self.bytes))
}

///|
fn decode_secret(bytes : Bytes) -> String raise GetpassError {
  @utf8.decode(bytes) catch {
    _ => raise InvalidUtf8
  }
}

///|
fn is_continuation(byte : Byte) -> Bool {
  byte is (b'\x80'..<=b'\xbf')
}

///|
/// Edits a line from the keys `read` returns, as codes of `Input::from_code`,
/// writing what the screen should show to `echo`.
async fn edit_line(
  keys : Keys,
  read : () -> Int32,
  echo : async (String) -> Unit raise GetpassError,
) -> String raise GetpassError {
  let editor = LineEditor::new(keys)
  while true {
    match editor.step(Input::from_code(read())) {
      Echo(text) => echo(text)
      Submit => break
      Fail(error) => raise error
    }
  }
  editor.secret()
}
