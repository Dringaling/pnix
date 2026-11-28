#!/usr/bin/awk -f
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Wrap rendered terminal text at word boundaries while keeping ANSI SGR codes.
# Lines with a background colour (rendered code blocks) are left untouched.
#
# Usage: awk -v width=80 -f ansi-wrap.awk < rendered.txt

BEGIN {
  if (width == 0) {
    width = 80
  }
  esc = sprintf("%c", 27)
  active = ""
}

function is_alpha(c) {
  return (c >= "A" && c <= "Z") || (c >= "a" && c <= "z")
}

# Visible length of s, ignoring ANSI escape sequences.
function visible_length(s,    i, c, in_esc, len) {
  len = 0
  in_esc = 0
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (in_esc) {
      if (is_alpha(c)) {
        in_esc = 0
      }
      continue
    }
    if (c == esc) {
      in_esc = 1
      continue
    }
    len++
  }
  return len
}

# Track the SGR sequences that remain active after printing s.
function update_active(s,    i, c, seq, in_esc) {
  in_esc = 0
  seq = ""
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (in_esc) {
      seq = seq c
      if (is_alpha(c)) {
        if (c == "m") {
          if (seq == "[m" || seq == "[0m") {
            active = ""
          } else {
            active = active esc seq
          }
        }
        in_esc = 0
        seq = ""
      }
      continue
    }
    if (c == esc) {
      in_esc = 1
      seq = ""
    }
  }
}

# Split s into words, keeping ANSI sequences attached and code spans whole.
function tokenize(s, words,    i, c, buf, pending, in_esc, n) {
  n = 0
  buf = ""
  pending = ""
  in_esc = 0
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (in_esc) {
      buf = buf c
      if (is_alpha(c)) {
        in_esc = 0
      }
      continue
    }
    if (c == esc) {
      in_esc = 1
      buf = buf c
      continue
    }
    if (c == " " || c == "\t") {
      if (visible_length(buf) > 0) {
        words[++n] = pending buf
        pending = ""
        buf = ""
      } else if (buf != "") {
        pending = pending buf
        buf = ""
      }
      continue
    }
    buf = buf c
  }
  if (visible_length(buf) > 0) {
    words[++n] = pending buf
  } else if (buf != "") {
    pending = pending buf
  }
  if (pending != "" && n > 0) {
    words[n] = words[n] pending
  }
  return n
}

function wrap_line(line,    words, n, i, out, len, wlen, reset) {
  reset = (active == "") ? "" : esc "[0m"

  if (index(line, "48;5;") > 0) {
    print line
    update_active(line)
    return
  }
  if (visible_length(line) <= width) {
    print line
    update_active(line)
    return
  }

  n = tokenize(line, words)
  if (n == 0) {
    print line
    return
  }

  out = active words[1]
  update_active(words[1])
  len = visible_length(words[1])
  for (i = 2; i <= n; i++) {
    wlen = visible_length(words[i])
    if (len + 1 + wlen <= width) {
      out = out " " words[i]
      len = len + 1 + wlen
      update_active(words[i])
    } else {
      reset = (active == "") ? "" : esc "[0m"
      print out reset
      out = active words[i]
      len = wlen
      update_active(words[i])
    }
  }
  print out
}

{
  wrap_line($0)
}
