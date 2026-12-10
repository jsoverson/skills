#!/usr/bin/env nu

# Pure functions over a parsed grilling session record (the output of `open session.json`).

const KEYWORDS = [superseded reask]

# The numeric part of a question id: Q13 -> 13. Null when the key is not a question id.
export def qnum []: string -> any {
  let m = ($in | parse --regex '^Q(?<n>[0-9]+)$')
  if ($m | is-empty) { null } else { $m.0.n | into int }
}

def str-or-empty []: any -> string {
  if $in == null { "" } else { $in | into string }
}

# Status from the user's fields alone: open, accepted, answered, superseded, or reask.
def answer-status []: record -> string {
  let q = $in
  let choice = ($q.choice? | str-or-empty)
  let note = ($q.note? | str-or-empty)
  match $choice {
    "superseded" => "superseded"
    "reask" => "reask"
    "" => { if $note != "" { "answered" } else { "open" } }
    _ => "accepted"
  }
}

# Status derived from choice, note, and the agent's dropped and overridden_by.
# One of: open, accepted, answered, superseded, reask, dropped, overridden.
# A user answer wins over dropped; overridden_by wins over an accepted or answered question.
export def status []: record -> string {
  let q = $in
  let base = ($q | answer-status)
  if $base == "open" and ($q.dropped? | str-or-empty) != "" {
    "dropped"
  } else if $base in [accepted answered] and ($q.overridden_by? | str-or-empty) != "" {
    "overridden"
  } else {
    $base
  }
}

# Questions as a table sorted by id, with every field present.
export def questions []: record -> table {
  let doc = $in
  $doc
  | transpose key value
  | where {|r| ($r.key | qnum) != null }
  | each {|r|
      let q = $r.value
      let row = {
        id: $r.key
        n: ($r.key | qnum)
        round: ($q.round? | default 0)
        title: ($q.title? | str-or-empty)
        body: ($q.body? | str-or-empty)
        recs: ($q.recs? | default {})
        recommended: ($q.recommended? | str-or-empty)
        choice: ($q.choice? | str-or-empty)
        note: ($q.note? | str-or-empty)
        dropped: ($q.dropped? | str-or-empty)
        replaces: ($q.replaces? | str-or-empty)
        overridden_by: ($q.overridden_by? | str-or-empty)
      }
      $row | insert status ($row | status)
    }
  | sort-by n
}

# The highest round number in the session; 0 when it has none.
export def latest-round []: record -> int {
  $in.round? | default {} | columns | into int | append 0 | math max
}

# The session with a round added, numbered one past the latest.
export def add-round [decides: string]: record -> record {
  let doc = $in
  $doc | upsert round ($doc.round? | default {} | insert (($doc | latest-round) + 1 | into string) {decides: $decides})
}

# The id the next question gets.
export def next-id []: record -> string {
  $"Q(($in | questions | length) + 1)"
}

# The session with `items` added as the next questions, in order, in `round`. An item holds the
# agent's fields; the user's `choice` and `note` are added empty whatever the item says.
export def add-questions [round: int, items: list<record>]: record -> record {
  let doc = $in
  let first = (($doc | questions | length) + 1)
  $items | enumerate | reduce --fold $doc {|e, acc|
    $acc | insert $"Q($first + $e.index)" ({round: $round} | merge $e.item | merge {choice: "", note: ""})
  }
}

# Validation errors for a session record, one string per error. Empty when valid.
export def validate []: record -> list<string> {
  let doc = $in
  let qs = ($doc | questions)
  let rounds = ($doc.round? | default {} | columns)
  let ids = ($qs | get id)

  let top = ($doc | columns | where {|k| ($k | qnum) == null and $k not-in [topic goal round] }
    | each {|k| $"($k): unknown top-level key; questions are named Q<n>" })

  let header = ([topic goal] | where {|k| ($doc | get -o $k | str-or-empty) == "" }
    | each {|k| $"($k): missing" })

  let sequence = ($qs | enumerate | where {|e| $e.item.n != ($e.index + 1) }
    | first 1
    | each {|e| $"($e.item.id): ids must run Q1, Q2, ... without gaps; expected Q($e.index + 1)" })

  let per_question = ($qs | each {|q|
    let letters = ($q.recs | columns)
    [
      (if $q.round == 0 { "round is missing" })
      (if $q.round != 0 and ($q.round | into string) not-in $rounds { $"round ($q.round) has no [round.($q.round)] table" })
      (if $q.title == "" { "title is missing" })
      (if $q.body == "" { "body is missing" })
      (if ($letters | is-empty) { "needs at least one rec" })
      ($letters | where {|l| $l !~ '^[a-h]$' } | each {|l| $"rec '($l)' must be a single letter a-h" })
      (if $q.recommended == "" { "recommended is missing" })
      (if $q.recommended != "" and $q.recommended not-in $letters { $"recommended '($q.recommended)' is not a rec" })
      (if $q.choice != "" and $q.choice not-in $letters and $q.choice not-in $KEYWORDS {
        $"choice '($q.choice)' must be empty, a rec letter, superseded, or reask"
      })
      (if $q.replaces != "" and $q.replaces not-in $ids { $"replaces '($q.replaces)' does not exist" })
      (if $q.replaces != "" and $q.replaces in $ids and ($qs | where id == $q.replaces | first | get choice) != "reask" {
        $"replaces '($q.replaces)', which is not marked reask"
      })
      (if $q.overridden_by != "" and $q.status != "overridden" {
        "overridden_by is only for an accepted or answered question; use dropped on an open one"
      })
      (if $q.overridden_by != "" and $q.overridden_by not-in $ids { $"overridden_by '($q.overridden_by)' does not exist" })
      (if $q.overridden_by != "" and $q.overridden_by in $ids and ($q.overridden_by | qnum) <= $q.n {
        $"overridden_by '($q.overridden_by)' must be a later question"
      })
      (if $q.overridden_by != "" and $q.overridden_by in $ids
        and ($qs | where id == $q.overridden_by | first | get status) not-in [accepted answered overridden] {
        $"overridden_by '($q.overridden_by)', which has no answer"
      })
    ]
    | flatten
    | compact
    | each {|e| $"($q.id): ($e)" }
  } | flatten)

  [$top $header $sequence $per_question] | flatten
}

def indent-rest []: string -> string {
  $in | lines | str join "\n    "
}

def digest-line []: record -> string {
  let q = $in
  let note = (if $q.note == "" { "" } else { $"  -- ($q.note | indent-rest)" })
  match $q.status {
    "accepted" => {
      let rec = ($q.recs | get -o $q.choice | str-or-empty)
      $"($q.id) ($q.title): [($q.choice)] ($rec | indent-rest)($note)"
    }
    "answered" => $"($q.id) ($q.title): (char lparen)freeform(char rparen) ($q.note | indent-rest)"
    _ => $"($q.id) ($q.title): ($q.status)($note)"
  }
}

def id-list [label: string, items: list<string>]: nothing -> list<string> {
  if ($items | is-empty) { [] } else { [$"($label): ($items | str join ', ')"] }
}

def with-reason [reason: string]: string -> string {
  if $reason == "" { $in } else { $"($in) (char lparen)($reason)(char rparen)" }
}

# The answers in force: one line per accepted, answered, or reask question. Questions that no
# longer decide anything (superseded, overridden, dropped) shrink to ids, so a reversed answer
# is not repeated as if it still held. Open questions are left out: the digest reports answers,
# and whether anything is still undecided is the agent's call.
export def digest []: record -> string {
  let qs = ($in | questions)
  let current = ($qs | where status in [accepted answered reask] | each { digest-line })
  [
    ...$current
    ...(id-list superseded ($qs | where status == superseded | each {|q| $q.id | with-reason ($q.note | lines | str join ' ') }))
    ...(id-list overridden ($qs | where status == overridden | each {|q| $"($q.id) by ($q.overridden_by)" }))
    ...(id-list dropped ($qs | where status == dropped | each {|q| $q.id | with-reason $q.dropped }))
  ] | str join "\n"
}

# Order for the review table: open first, dropped last, then by id.
export def review-order []: table -> list<string> {
  let rank = {open: 0, reask: 1, answered: 1, accepted: 1, superseded: 1, overridden: 2, dropped: 2}
  $in | sort-by {|q| [($rank | get $q.status) $q.n] } | get id
}

# The fields an action writes, or null when the action does not apply to the question.
export def answer-for [action: string, value?: string]: record -> any {
  let q = $in
  match $action {
    "pick" => { if $value in ($q.recs | columns) { {choice: $value} } }
    "recommended" => { if $q.recommended != "" { {choice: $q.recommended} } }
    "superseded" => {choice: "superseded"}
    "reask" => {choice: "reask"}
    "clear" => {choice: "", note: ""}
    "note" => {note: ($value | default "")}
    _ => null
  }
}

const STATUS_STYLE = {
  open: {icon: "🟡", color: yellow}
  accepted: {icon: "✅", color: green}
  answered: {icon: "📝", color: green_bold}
  reask: {icon: "🔁", color: cyan}
  superseded: {icon: "⏩", color: magenta}
  overridden: {icon: "🔀", color: blue}
  dropped: {icon: "🚫", color: dark_gray}
}

def paint [color: string]: string -> string {
  $"(ansi $color)($in)(ansi reset)"
}

# Preview text for one question row, with ANSI colors. ✅ marks the answer in force: the chosen
# rec (green), or the note when the user wrote their own. `*` marks the agent's recommendation,
# yellow italic while it is not the choice.
export def preview []: record -> string {
  let q = $in
  let rule = ("" | fill -c "─" -w 32 | paint dark_gray)
  let style = ($STATUS_STYLE | get $q.status)
  let recs = ($q.recs | transpose letter text | each {|r|
    let star = (if $r.letter == $q.recommended { "*" } else { " " })
    let line = $"($star)($r.letter)) ($r.text)"
    if $r.letter == $q.choice {
      $"✅ ($line)" | paint green
    } else if $r.letter == $q.recommended {
      $"   ($line)" | paint yellow_italic
    } else {
      $"   ($line)"
    }
  })
  let picked = (if $q.choice in [superseded reask ""] { "" } else { $" [($q.choice)]" })
  [
    ($"❓ ($q.id), round ($q.round): ($q.title)" | paint attr_bold)
    $rule
    ($q.body | str trim)
    ""
    ...$recs
    $rule
    $"status: ($'($style.icon) ($q.status)($picked)' | paint $style.color)"
    ...(if $q.note == "" { [] } else if $q.status == "answered" { [($"✅ note: ($q.note)" | paint green_bold)] } else { [$"note: ($q.note)"] })
    ...(if $q.dropped == "" { [] } else { [$"dropped: ($q.dropped)"] })
    ...(if $q.replaces == "" { [] } else { [$"replaces: ($q.replaces)"] })
    ...(if $q.overridden_by == "" { [] } else { [$"overridden by: ($q.overridden_by)"] })
  ] | str join "\n"
}
