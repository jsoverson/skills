#!/usr/bin/env nu

# Terminal UI for answering a grilling session file. Run it in a real terminal, not inside an agent session.
#
# Every key press re-reads the file, merges in the one change, and saves it, so questions an agent
# appends while the UI is open survive.
use grill.nu

const KEYS = "a-h pick  enter rec  s superseded  r reask  x clear  tab note  space scroll  v layout  m select text  q quit"

# Below this terminal width, `--layout auto` stacks the panes.
const STACK_BELOW = 120

# Share of the terminal width the table pane gets in the side-by-side layout.
const SIDE_TABLE_PCT = 45

# Lines the preview moves per press of space.
# shortcut: a fixed step, since a hook cannot read the pane height; derive it from the pane if the tui exposes one.
const SCROLL_STEP = 8

# Where `v` saves the layout, so the next run opens in it.
const LAYOUT_FILE = "grilling-layout"

# Display width of a status, wide enough for "superseded".
const STATUS_WIDTH = 10

# Characters of a table row that hold the label: the width less the borders and the "▶ " marker.
export def label-width [layout: string, term_width: int] {
  let pane = (if $layout == "side" { $term_width * $SIDE_TABLE_PCT // 100 } else { $term_width })
  [($pane - 4) 24] | math max
}

# One table row as text: id on the left, the title filling the middle, the status on the right.
# The table widget splits columns evenly, so a single padded column gives the title the room.
export def row-label [width: int]: record -> string {
  let q = $in
  let title_width = ([($width - 6 - $STATUS_WIDTH) 8] | math max)
  let title = (if ($q.title | str length -g) > $title_width {
    ($q.title | str substring -g 0..($title_width - 2)) + "…"
  } else {
    $q.title | fill -w $title_width
  })
  $"($q.id | fill -w 4) ($title) ($q.shown | fill -a r -w $STATUS_WIDTH)"
}

# The table header: the row-label layout applied to the column names. It is also the label
# column's key, since the widget prints the key as the header.
export def header-label [width: int] {
  {id: "id", title: "title", shown: "status"} | row-label $width
}

# Merge answer fields into one question on disk.
def save-answer [file: path, id: string, fields: record] {
  open $file | merge deep {$id: $fields} | to json --indent 2 | save -f $file
}

# Table rows for the UI, in a fixed order so the highlighted row stays put after an edit.
# Questions not in `order` (appended since launch) go last. Preview text is computed here because
# module commands are not reachable from inside a `tui preview` closure.
export def rows [file: path, order: list<string>, width: int = 60] {
  let qs = (open $file | grill questions)
  let known = ($order | each {|id| $qs | where id == $id } | flatten)
  let added = ($qs | where id not-in $order)
  [...$known ...$added] | each {|q|
    let shown = (match $q.status {
      # ANSI is printed literally in table rows, so glyphs stand in for color: ✓ a rec, ✔ the user's own answer.
      "accepted" => $"✓ ($q.choice)"
      "answered" => "✔ answered"
      "dropped" => "dropped"
      _ => $q.status
    })
    let q = ($q | insert shown $shown)
    $q | insert (header-label $width) ($q | row-label $width) | insert text ($q | grill preview) | insert scroll 0
  }
}

# The preview widget takes no focus and no keys, so scrolling is done in the data: a hook that
# drops the next SCROLL_STEP lines from the highlighted row's preview text, and returns to the
# top once past the end. Any other action rebuilds the rows, which resets the scroll.
export def scroll [file: path, order: list<string>, width: int] {
  {|s|
    let row = ($s.values.questions.row? | default null)
    if $row == null { return null }
    rows $file $order $width | each {|r|
      if $r.id != $row.id { return $r }
      let lines = ($r.text | lines)
      let next = ($row.scroll + $SCROLL_STEP)
      let at = (if $next >= ($lines | length) { 0 } else { $next })
      $r | update scroll $at | update text ($lines | skip $at | str join "\n")
    }
  }
}

# A hook that applies `action` to the highlighted question and returns the refreshed rows.
export def act [file: path, order: list<string>, width: int, action: string, value?: string] {
  {|s|
    let row = ($s.values.questions.row? | default null)
    if $row == null { return null }
    let value = (if $action == "note" { $s.values.note? | default "" } else { $value })
    let q = (open $file | grill questions | where id == $row.id)
    if ($q | is-empty) { return null }
    let fields = ($q | first | grill answer-for $action $value)
    if $fields == null { return null }
    save-answer $file $row.id $fields
    rows $file $order $width
  }
}

# Resolve `auto` to `side` or `stacked` for a terminal `width` columns wide.
export def resolve-layout [layout: string, width: int] {
  match $layout {
    "auto" => (if $width < $STACK_BELOW { "stacked" } else { "side" })
    "side" | "stacked" => $layout
    _ => (error make {msg: $"--layout must be auto, side, or stacked, not '($layout)'"})
  }
}

# The layout to open in: an explicit `--layout` wins, then the layout `v` last saved, then auto.
export def start-layout [flag: string, saved: any, width: int] {
  resolve-layout (if $flag == "auto" and $saved != null { $saved } else { $flag }) $width
}

export def other-layout [layout: string] {
  if $layout == "side" { "stacked" } else { "side" }
}

# What the main loop does after `tui run` returns: save a note, toggle the layout or mouse capture, or stop.
export def next-step [result: record] {
  let selected = ($result.selected? | default null)
  if $result.action == "submit" and $result.focused == "note" {
    {kind: note, id: ($result.values.questions.row?.id? | default null), note: ($result.values.note? | default "")}
  } else if $result.action == "submit" and ($selected | describe | str starts-with "record") and ($selected.toggle? != null) {
    {kind: $selected.toggle}
  } else {
    {kind: quit}
  }
}

# Side by side: table left, preview and note box right. Stacked: table, preview, note box top to bottom.
def panes [layout: string, width: int] {
  let base = $in
  let table = (tui table --id questions --columns [(header-label $width)] --title questions --focus)
  let preview = (tui preview --id pv --from questions {|q| $q.text })
  let note = (tui textbox --id note --title "note (enter or ctrl+s saves)")
  if $layout == "stacked" {
    $base | tui split --vertical --sizes [40% 1fr 3] [$table $preview $note]
  } else {
    $base | tui split --sizes [$"($SIDE_TABLE_PCT)%" 1fr] [$table (tui split --vertical --sizes [1fr 3] [$preview $note])]
  }
}

export def ui [file: path, order: list<string>, layout: string = "side", term_width: int = 120] {
  let letters = [a b c d e f g h]
  let w = (label-width $layout $term_width)
  let base = (rows $file $order $w
    | tui label --titlebar (open $file | get -o topic | default ($file | path basename))
    | panes $layout $w
    | tui label --status $KEYS
    | tui bind enter (act $file $order $w recommended)
    | tui bind s (act $file $order $w superseded)
    | tui bind r (act $file $order $w reask)
    | tui bind x (act $file $order $w clear)
    | tui bind ctrl+s (act $file $order $w note)
    | tui bind space (scroll $file $order $w)
    | tui bind v {|s| {action: submit, selected: {toggle: layout}} }
    | tui bind m {|s| {action: submit, selected: {toggle: mouse}} })
  $letters | reduce --fold $base {|l, t| $t | tui bind $l (act $file $order $w pick $l) }
}

# Answer a grilling session file. `v` switches between side-by-side and stacked panes. `m` turns
# mouse capture off so the terminal can select text to copy, and back on; while it is off the
# preview does not scroll, since the wheel is its only scroll control.
def main [
  file: path
  --layout: string = "auto"  # auto, side, or stacked; auto uses the layout `v` last saved, else stacks below 120 columns
] {
  let errors = (open $file | grill validate)
  if not ($errors | is-empty) {
    $errors | each {|e| print $e } | ignore
    exit 1
  }
  let order = (open $file | grill questions | grill review-order)
  let saved = ($nu.data-dir | path join $LAYOUT_FILE)
  mut layout = (start-layout $layout (if ($saved | path exists) { open --raw $saved | str trim }) (term size).columns)
  mut mouse = true
  loop {
    let step = (next-step (ui $file $order $layout (term size).columns | tui run --no-mouse=(not $mouse)))
    match $step.kind {
      # Enter in the note box submits the whole UI; save the note and reopen.
      "note" => { if $step.id != null { save-answer $file $step.id {note: $step.note} } }
      "layout" => {
        $layout = (other-layout $layout)
        mkdir ($saved | path dirname)
        $layout | save -f $saved
      }
      "mouse" => { $mouse = (not $mouse) }
      _ => break
    }
  }
  open $file | grill digest | print
  touch $"($file).done"  # answers.nu, the prompt hook, digests marked files
}
