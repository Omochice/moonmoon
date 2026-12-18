#include <moonbit.h>
#include <stdint.h>

#ifdef _WIN32
#include <windows.h>
#else
#include <errno.h>
#include <termios.h>
#include <unistd.h>
#endif

#define TTY_END_OF_INPUT (-1)
#define TTY_READ_FAILED (-2)
#define TTY_KEY_DISABLED (-1)

int32_t omochice_getpass_is_terminal(void) {
#ifdef _WIN32
  DWORD mode;
  return GetConsoleMode(GetStdHandle(STD_INPUT_HANDLE), &mode) ? 1 : 0;
#else
  return isatty(STDIN_FILENO) ? 1 : 0;
#endif
}

/*
 * The mode to restore lives here rather than in a MoonBit value, because only
 * one prompt can own the terminal at a time.
 * Keeping it in C spares the MoonBit side an opaque type that would exist only
 * to be handed back.
 */
static int tty_saved = 0;

#ifdef _WIN32

static DWORD tty_saved_mode;

/*
 * A console has no configurable editing keys, so these are the bytes it sends
 * for Backspace, Ctrl-U, Ctrl-C and Ctrl-Z, Windows' end-of-file key.
 */
int32_t omochice_getpass_enter_raw_mode(int32_t *keys) {
  keys[0] = 0x08;
  keys[1] = 0x15;
  keys[2] = 0x03;
  keys[3] = 0x1a;
  HANDLE in = GetStdHandle(STD_INPUT_HANDLE);
  if (!GetConsoleMode(in, &tty_saved_mode)) return 0;
  DWORD raw = tty_saved_mode &
              ~(DWORD)(ENABLE_LINE_INPUT | ENABLE_ECHO_INPUT | ENABLE_PROCESSED_INPUT);
  if (!SetConsoleMode(in, raw)) return 0;
  tty_saved = 1;
  return 1;
}

int32_t omochice_getpass_read_byte(void) {
  unsigned char c;
  DWORD got;
  if (!ReadFile(GetStdHandle(STD_INPUT_HANDLE), &c, 1, &got, NULL)) return TTY_READ_FAILED;
  return got == 0 ? TTY_END_OF_INPUT : c;
}

void omochice_getpass_restore_mode(void) {
  if (!tty_saved) return;
  SetConsoleMode(GetStdHandle(STD_INPUT_HANDLE), tty_saved_mode);
  tty_saved = 0;
}

#else

static struct termios tty_saved_attrs;

static int32_t tty_control_key(cc_t key) {
  return key == _POSIX_VDISABLE ? TTY_KEY_DISABLED : key;
}

/*
 * Only ICANON, ECHO and ISIG are cleared rather than everything cfmakeraw
 * clears, because keeping OPOST lets the closing "\n" also return the cursor.
 * ISIG is cleared so that Ctrl-C arrives as a byte and the mode is restored
 * before failing, instead of the signal killing the process with echo off.
 */
int32_t omochice_getpass_enter_raw_mode(int32_t *keys) {
  if (tcgetattr(STDIN_FILENO, &tty_saved_attrs) != 0) return 0;
  keys[0] = tty_control_key(tty_saved_attrs.c_cc[VERASE]);
  keys[1] = tty_control_key(tty_saved_attrs.c_cc[VKILL]);
  keys[2] = tty_control_key(tty_saved_attrs.c_cc[VINTR]);
  keys[3] = tty_control_key(tty_saved_attrs.c_cc[VEOF]);
  struct termios raw = tty_saved_attrs;
  raw.c_lflag &= ~(tcflag_t)(ICANON | ECHO | ISIG);
  raw.c_cc[VMIN] = 1;
  raw.c_cc[VTIME] = 0;
  if (tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw) != 0) return 0;
  tty_saved = 1;
  return 1;
}

int32_t omochice_getpass_read_byte(void) {
  for (;;) {
    unsigned char c;
    ssize_t got = read(STDIN_FILENO, &c, 1);
    if (got == 1) return c;
    if (got == 0) return TTY_END_OF_INPUT;
    if (errno != EINTR) return TTY_READ_FAILED;
  }
}

void omochice_getpass_restore_mode(void) {
  if (!tty_saved) return;
  tcsetattr(STDIN_FILENO, TCSAFLUSH, &tty_saved_attrs);
  tty_saved = 0;
}

#endif
