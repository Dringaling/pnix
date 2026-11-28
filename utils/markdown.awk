#!/usr/bin/awk -f
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Terminal formatter for pnix markdown: wraps prose at word boundaries and
# turns tables wider than the viewport into lists.
#
# Usage: awk -v width=80 -f markdown.awk < input.md

BEGIN {
  if (width == 0) {
    width = 80
  }
  in_code = 0
  table_rows = 0
}

# Return n spaces.
function spaces(n,    s) {
  s = ""
  while (n-- > 0) {
    s = s " "
  }
  return s
}

# Strip leading and trailing blanks.
function trim(s) {
  sub(/^[ \t]+/, "", s)
  sub(/[ \t]+$/, "", s)
  return s
}

# Split a line into words, keeping `code spans` together.
function tokenize(s, words,    i, c, buf, in_span, n) {
  n = 0
  buf = ""
  in_span = 0
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (c == "`") {
      in_span = !in_span
      buf = buf c
      continue
    }
    if (!in_span && (c == " " || c == "\t")) {
      if (buf != "") {
        words[++n] = buf
        buf = ""
      }
      continue
    }
    buf = buf c
  }
  if (buf != "") {
    words[++n] = buf
  }
  return n
}

# Wrap one markdown line at word boundaries, preserving list markers.
function wrap_line(line,    indent, body, marker, first, cont, words, n, i, word, out, len) {
  match(line, /^[ \t]*/)
  indent = substr(line, 1, RLENGTH)
  body = substr(line, RLENGTH + 1)
  marker = ""
  if (match(body, /^([-*+]|[0-9]+\.)[ \t]+/)) {
    marker = substr(body, 1, RLENGTH)
    body = substr(body, RLENGTH + 1)
  }
  first = indent marker
  cont = spaces(length(first))
  n = tokenize(body, words)
  out = ""
  len = 0
  for (i = 1; i <= n; i++) {
    word = words[i]
    if (len == 0) {
      out = word
      len = length(word)
    } else if (length(first) + len + 1 + length(word) <= width) {
      out = out " " word
      len = len + 1 + length(word)
    } else {
      print first out
      first = cont
      out = word
      len = length(word)
    }
  }
  if (out != "") {
    print first out
  } else {
    print ""
  }
}

# Split a table row into cells; \| and | inside `code` stay in the cell.
function split_cells(line, cells,    i, c, buf, prev, in_span, n) {
  sub(/^[ \t]*\|/, "", line)
  sub(/\|[ \t]*$/, "", line)
  n = 0
  buf = ""
  prev = ""
  in_span = 0
  for (i = 1; i <= length(line); i++) {
    c = substr(line, i, 1)
    if (c == "`") {
      in_span = !in_span
    }
    if (c == "|" && !in_span && prev != "\\") {
      cells[++n] = trim(buf)
      buf = ""
    } else {
      buf = buf c
    }
    prev = c
  }
  cells[++n] = trim(buf)
  return n
}

# True when the row is the | --- | separator.
function is_separator(line,    cells, n, i) {
  n = split_cells(line, cells)
  for (i = 1; i <= n; i++) {
    if (cells[i] !~ /^:?-+:?$/) {
      return 0
    }
  }
  return 1
}

# Estimated rendered width of the collected table.
function table_width(    r, cells, n, i, cols, maxw, total) {
  cols = 0
  for (r = 1; r <= table_rows; r++) {
    n = split_cells(table[r], cells)
    if (n > cols) {
      cols = n
    }
  }
  total = 0
  for (i = 1; i <= cols; i++) {
    maxw = 0
    for (r = 1; r <= table_rows; r++) {
      n = split_cells(table[r], cells)
      if (i <= n && length(cells[i]) > maxw) {
        maxw = length(cells[i])
      }
    }
    total = total + maxw
  }
  return total + 3 * (cols - 1) + 2
}

# Print the collected table: unchanged when it fits, as lists when too wide.
function flush_table(    r, cells, n, header_row, header_count, header, cols, i, out, label) {
  if (table_rows == 0) {
    return
  }
  if (table_width() <= width) {
    for (r = 1; r <= table_rows; r++) {
      print table[r]
    }
    table_rows = 0
    return
  }

  header_row = 0
  cols = 0
  for (r = 1; r <= table_rows; r++) {
    if (is_separator(table[r])) {
      continue
    }
    if (header_row == 0) {
      header_row = r
      header_count = split_cells(table[r], header)
    }
    n = split_cells(table[r], cells)
    if (n > cols) {
      cols = n
    }
  }
  for (r = header_row + 1; r <= table_rows; r++) {
    if (is_separator(table[r])) {
      continue
    }
    n = split_cells(table[r], cells)
    if (n == 0 || cells[1] == "") {
      continue
    }
    if (cols <= 2) {
      out = "- " cells[1]
      for (i = 2; i <= n; i++) {
        out = out ": " cells[i]
      }
      wrap_line(out)
    } else {
      wrap_line("- " cells[1])
      for (i = 2; i <= n; i++) {
        label = header[i]
        gsub(/`/, "", label)
        label = trim(label)
        if (label != "") {
          label = label ": "
        }
        wrap_line("  - " label cells[i])
      }
    }
  }
  table_rows = 0
}

/^[ \t]*```/ {
  flush_table()
  in_code = !in_code
  print
  next
}

in_code {
  print
  next
}

/^[ \t]*\|/ {
  table[++table_rows] = $0
  next
}

{
  flush_table()
  if ($0 ~ /^[ \t]*$/ || $0 ~ /^[ \t]*#/ || $0 ~ /^[ \t]*---[ \t]*$/) {
    print
    next
  }
  wrap_line($0)
}

END {
  flush_table()
}
