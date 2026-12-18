///|
/// A caller prints the error to the user as is, so the text must carry nothing but the message.
test "the error is shown as its message alone" {
  let error : GetpassError = Message("could not read from the terminal")
  assert_eq(error.to_string(), "could not read from the terminal")
  assert_eq("\{error}", "could not read from the terminal")
}
