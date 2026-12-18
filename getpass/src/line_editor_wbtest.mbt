///|
/// Feeds every key and fails unless each one keeps the line open, so a test can
/// state the expected echo of a whole typing sequence at once.
fn LineEditor::type_keys(self : LineEditor, keys : Bytes) -> String raise {
  let echoed = StringBuilder()
  for key in keys {
    match self.step(Key(key)) {
      Echo(text) => echoed.write_string(text)
      _ => fail("\{key} ended the line")
    }
  }
  echoed.to_string()
}

///|
/// The keys `stty sane` configures.
let stty_sane : Keys = {
  erase: Some(b'\x7f'),
  kill: Some(b'\x15'),
  interrupt: Some(b'\x03'),
  end_of_file: Some(b'\x04'),
}

///|
let all_disabled : Keys = {
  erase: None,
  kill: None,
  interrupt: None,
  end_of_file: None,
}

///|
fn typed(keys : Bytes, config~ : Keys = stty_sane) -> LineEditor raise {
  let editor = LineEditor::new(config)
  ignore(editor.type_keys(keys))
  editor
}

///|
test "each typed ASCII character echoes one asterisk" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"abc"), "***")
  assert_eq(editor.secret(), "abc")
}

///|
test "a space is the first byte that is typed rather than ignored" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b" \x1f"), "*")
  assert_eq(editor.secret(), " ")
}

///|
test "a multibyte character echoes a single asterisk" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"\xc3\xbc\xe3\x81\x82"), "**")
  assert_eq(editor.secret(), "üあ")
}

///|
test "carriage return submits the line" {
  assert_true(typed(b"ab").step(Key(b'\r')) is Submit)
}

///|
test "line feed submits the line" {
  assert_true(typed(b"ab").step(Key(b'\n')) is Submit)
}

///|
test "the end-of-file key submits the line" {
  assert_true(typed(b"ab").step(Key(b'\x04')) is Submit)
}

///|
test "the end of input submits the line" {
  assert_true(typed(b"ab").step(EndOfInput) is Submit)
}

///|
test "a failed read ends the line with an error" {
  assert_true(
    typed(b"ab").step(Unreadable)
    is Fail(ReadFailed("could not read from the terminal")),
  )
}

///|
test "the interrupt key cancels the line" {
  assert_true(typed(b"ab").step(Key(b'\x03')) is Fail(Cancelled))
}

///|
test "backspace erases the last character and the asterisk" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"ab\x7f"), "**\b \b")
  assert_eq(editor.secret(), "a")
}

///|
test "Ctrl-H erases like backspace" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"ab\x08"), "**\b \b")
  assert_eq(editor.secret(), "a")
}

///|
test "backspace on an empty line echoes nothing" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"\x7f\x08"), "")
  assert_eq(editor.secret(), "")
}

///|
test "backspace erases a whole multibyte character" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"a\xe3\x81\x82\x7f"), "**\b \b")
  assert_eq(editor.secret(), "a")
}

///|
test "backspace over stray continuation bytes erases them without echo" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"\x81\x82\x7f"), "")
  assert_eq(editor.type_keys(b"a\x7f"), "*\b \b")
  assert_eq(editor.secret(), "")
}

///|
test "backspace stops at the lead byte of the erased character" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"\xc3\xbc\xc3\xbc\x7f"), "**\b \b")
  assert_eq(editor.secret(), "ü")
}

///|
test "the kill key erases every character and one asterisk per character" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"a\xc3\xbcb\x15"), "***\b \b\b \b\b \b")
  assert_eq(editor.secret(), "")
}

///|
test "the kill key on an empty line echoes nothing" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"\x15"), "")
  assert_eq(editor.type_keys(b"a"), "*")
  assert_eq(editor.secret(), "a")
}

///|
test "a custom erase key erases the last character" {
  let editor = typed(b"", config={ ..stty_sane, erase: Some(b'#'), })
  assert_eq(editor.type_keys(b"ab#"), "**\b \b")
  assert_eq(editor.secret(), "a")
}

///|
test "backspace and Ctrl-H erase whatever the erase key is" {
  let editor = typed(b"", config=all_disabled)
  assert_eq(editor.type_keys(b"abc\x7f\x08"), "***\b \b\b \b")
  assert_eq(editor.secret(), "a")
}

///|
test "a disabled kill key does not match any byte" {
  let editor = typed(b"", config={ ..stty_sane, kill: None, })
  assert_eq(editor.type_keys(b"ab\x00\x15\xff"), "***")
  assert_eq(editor.bytes, [b'a', b'b', b'\xff'])
}

///|
test "a remapped interrupt key cancels and Ctrl-C no longer does" {
  let config = { ..stty_sane, interrupt: Some(b'\x07'), }
  let editor = typed(b"a\x03", config~)
  assert_true(editor.step(Key(b'\x07')) is Fail(Cancelled))
}

///|
test "a remapped end-of-file key submits and Ctrl-D no longer does" {
  let config = { ..stty_sane, end_of_file: Some(b'\x1a'), }
  let editor = typed(b"a\x04", config~)
  assert_true(editor.step(Key(b'\x1a')) is Submit)
}

///|
test "a remapped kill key erases the line and Ctrl-U no longer does" {
  let editor = typed(b"", config={ ..stty_sane, kill: Some(b'\x18'), })
  assert_eq(editor.type_keys(b"ab\x15\x18"), "**\b \b\b \b")
  assert_eq(editor.secret(), "")
}

///|
test "Enter submits even with every configurable key disabled" {
  assert_true(typed(b"a", config=all_disabled).step(Key(b'\r')) is Submit)
  assert_true(typed(b"a", config=all_disabled).step(Key(b'\n')) is Submit)
}

///|
test "with every configurable key disabled, their default bytes are ignored" {
  let editor = typed(b"", config=all_disabled)
  assert_eq(editor.type_keys(b"a\x03\x04\x15\x00"), "*")
  assert_eq(editor.secret(), "a")
}

///|
test "codes from C decode to keys, with -1 marking a disabled key" {
  let keys = Keys::from_codes([0, 255, -1, 4])
  assert_eq(keys.erase, Some(b'\x00'))
  assert_eq(keys.kill, Some(b'\xff'))
  assert_eq(keys.interrupt, None)
  assert_eq(keys.end_of_file, Some(b'\x04'))
}

///|
test "other control characters are ignored" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"\x00\x01\x02\x05\x09\x0c\x1f"), "")
  assert_eq(editor.secret(), "")
}

///|
test "an arrow key adds nothing to the line" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"a\x1b[Db\x1b[Ac"), "***")
  assert_eq(editor.secret(), "abc")
}

///|
test "a CSI sequence lasts through parameter bytes up to its final byte" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"\x1b[3;5 ?~a"), "*")
  assert_eq(editor.secret(), "a")
}

///|
test "the lowest final byte ends a CSI sequence" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"\x1b[?@a"), "*")
  assert_eq(editor.secret(), "a")
}

///|
test "the highest final byte ends a CSI sequence" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"\x1b[~a"), "*")
  assert_eq(editor.secret(), "a")
}

///|
test "DEL does not end a CSI sequence" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"a\x1b[\x7fA"), "*")
  assert_eq(editor.secret(), "a")
}

///|
test "Enter inside a CSI sequence is swallowed" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"\x1b[\rAa"), "*")
  assert_eq(editor.secret(), "a")
}

///|
test "an escape followed by a byte other than [ swallows only that byte" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"\x1bxa\x1bOAb"), "***")
  assert_eq(editor.secret(), "aAb")
}

///|
test "Ctrl-C right after an escape is swallowed" {
  let editor = LineEditor::new(stty_sane)
  assert_eq(editor.type_keys(b"\x1b\x03a"), "*")
  assert_eq(editor.secret(), "a")
}

///|
test "the end of input inside an escape sequence still submits" {
  assert_true(typed(b"a\x1b").step(EndOfInput) is Submit)
  assert_true(typed(b"a\x1b[").step(EndOfInput) is Submit)
}

///|
test "a line of exactly the maximum length is accepted" {
  let keys = Bytes::make(MAX_SECRET_BYTES, b'a')
  let editor = typed(keys)
  assert_eq(editor.secret().length(), MAX_SECRET_BYTES)
}

///|
test "a byte past the maximum length ends the line with an error" {
  let editor = typed(Bytes::make(MAX_SECRET_BYTES, b'a'))
  assert_true(
    editor.step(Key(b'a')) is Fail(TooLong),
  )
}

///|
test "a full line still accepts erasing and submitting" {
  let editor = typed(Bytes::make(MAX_SECRET_BYTES, b'a'))
  assert_eq(editor.type_keys(b"\x7fb"), "\b \b*")
  assert_true(editor.step(Key(b'\r')) is Submit)
}

///|
test "a line that is not UTF-8 fails to decode" {
  let editor = typed(b"\xff")
  let error = try editor.secret() catch {
    error => Some(error)
  } noraise {
    _ => None
  }
  assert_true(error is Some(InvalidUtf8))
}

///|
test "read codes from C map to keys, the end of input, and failures" {
  assert_true(Input::from_code(0) is Key(b'\x00'))
  assert_true(Input::from_code(255) is Key(b'\xff'))
  assert_true(Input::from_code(-1) is EndOfInput)
  assert_true(Input::from_code(-2) is Unreadable)
}

///|
/// Plays `keys` to `edit_line` as a terminal would, ending in the given read
/// code once the keys run out.
async fn play(keys : Bytes, last~ : Int32 = -1) -> (String, String) {
  let mut next = 0
  let echoed = StringBuilder()
  let secret = edit_line(
    stty_sane,
    () => {
      next += 1
      if next <= keys.length() {
        keys[next - 1].to_int()
      } else {
        last
      }
    },
    text => echoed.write_string(text),
  ) catch {
    error => "error: \{error}"
  }
  (echoed.to_string(), secret)
}

///|
async test "editing a line echoes masks and returns what remains" {
  assert_eq(play(b"ab\x7fc\xc3\xbc\x1b[D\r"), ("**\b \b**", "acü"))
}

///|
async test "editing stops at the submitting key and reads no further" {
  assert_eq(play(b"a\nb", last=-2), ("*", "a"))
}

///|
async test "editing returns what was typed when the input ends" {
  assert_eq(play(b"ab"), ("**", "ab"))
}

///|
async test "editing raises the error that ended the line" {
  assert_eq(play(b"a\x03"), ("*", "error: cancelled"))
  assert_eq(
    play(b"a", last=-2),
    ("*", "error: could not read from the terminal"),
  )
}

///|
async test "editing raises when the line is not UTF-8" {
  assert_eq(play(b"\xff\r"), ("*", "error: the input is not valid UTF-8"))
}
