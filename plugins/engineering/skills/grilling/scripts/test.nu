#!/usr/bin/env nu

# Tests for the grilling scripts. Run: nu test.nu
use std/assert
use grill.nu
use review.nu

const FIXTURE = path self fixtures/answered.json

def fixture [] { open $FIXTURE }

def scratch [] {
  let f = (mktemp --suffix .json)
  cp $FIXTURE $f
  $f
}

def with-question [id: string, fields: record] {
  fixture | merge deep {$id: $fields}
}

def "test status" [] {
  let qs = (fixture | grill questions | select id status)
  assert equal $qs [
    {id: Q1, status: accepted}
    {id: Q2, status: accepted}
    {id: Q3, status: answered}
    {id: Q4, status: superseded}
    {id: Q5, status: reask}
    {id: Q6, status: open}
    {id: Q7, status: dropped}
  ]
}

def "test an answer overrides dropped" [] {
  let q = (with-question Q7 {choice: a} | grill questions | where id == Q7 | first)
  assert equal $q.status accepted
}

def "test fixture is valid" [] {
  assert equal (fixture | grill validate) []
}

def "test validate catches bad fields" [] {
  let doc = (with-question Q1 {choice: z, recommended: c, recs: {ab: "x"}} | merge deep {Q2: {replaces: Q1}, Q3: {replaces: Q99}})
  let errors = ($doc | grill validate)
  assert ("Q1: choice 'z' must be empty, a rec letter, superseded, or reask" in $errors)
  assert ("Q1: recommended 'c' is not a rec" in $errors)
  assert ("Q1: rec 'ab' must be a single letter a-h" in $errors)
  assert ("Q2: replaces 'Q1', which is not marked reask" in $errors)
  assert ("Q3: replaces 'Q99' does not exist" in $errors)
}

def "test validate catches gaps and missing fields" [] {
  let doc = (fixture | reject Q3 | merge {Q9: {round: 2, title: "", body: "b", recs: {}}, stray: 1} | reject goal)
  let errors = ($doc | grill validate)
  assert ("Q4: ids must run Q1, Q2, ... without gaps; expected Q3" in $errors)
  assert ("Q9: round 2 has no [round.2] table" in $errors)
  assert ("Q9: title is missing" in $errors)
  assert ("Q9: needs at least one rec" in $errors)
  assert ("Q9: recommended is missing" in $errors)
  assert ("stray: unknown top-level key; questions are named Q<n>" in $errors)
  assert ("goal: missing" in $errors)
}

def "test digest" [] {
  assert equal (fixture | grill digest) ([
    "Q1 Use Redis as the cache store?: [a] Redis"
    "Q2 Invalidate on write?: [a] Delete the key on write  -- but only for user records"
    "Q3 TTL for list endpoints?: (freeform) no TTL; lists are not cached"
    "Q5 Shard keys by tenant?: reask  -- unclear what sharding means here"
    "superseded: Q4"
    "dropped: Q7 (Q3: lists are not cached)"
  ] | str join "\n")
}

def "test overridden_by retires an answered question" [] {
  let doc = (with-question Q2 {overridden_by: Q3})
  assert equal ($doc | grill questions | where id == Q2 | first | get status) overridden
  assert equal ($doc | grill validate) []
  let out = ($doc | grill digest)
  assert not ($out | str contains "Q2 Invalidate")
  assert str contains $out "overridden: Q2 by Q3"
}

def "test validate checks overridden_by" [] {
  let doc = (with-question Q6 {overridden_by: Q7} | merge deep {Q3: {overridden_by: Q1}, Q1: {overridden_by: Q99}, Q2: {overridden_by: Q6}})
  let errors = ($doc | grill validate)
  assert ("Q6: overridden_by is only for an accepted or answered question; use dropped on an open one" in $errors)
  assert ("Q3: overridden_by 'Q1' must be a later question" in $errors)
  assert ("Q1: overridden_by 'Q99' does not exist" in $errors)
  assert ("Q2: overridden_by 'Q6', which has no answer" in $errors)
}

def "test digest keeps the superseded note" [] {
  let out = (with-question Q4 {note: "no deploys any more"} | grill digest)
  assert str contains $out "superseded: Q4 (no deploys any more)"
}

def "test digest indents multi-line notes" [] {
  let out = (with-question Q3 {note: "line one\nline two"} | grill digest | lines | get 2)
  assert equal $out "Q3 TTL for list endpoints?: (freeform) line one"
}

def "test review order puts open first and dropped last" [] {
  assert equal (fixture | grill questions | grill review-order) [Q6 Q1 Q2 Q3 Q4 Q5 Q7]
}

def "test answer-for" [] {
  let q = (fixture | grill questions | where id == Q1 | first)
  assert equal ($q | grill answer-for pick b) {choice: b}
  assert equal ($q | grill answer-for pick c) null
  assert equal ($q | grill answer-for recommended) {choice: a}
  assert equal ($q | grill answer-for clear) {choice: "", note: ""}
  assert equal ($q | grill answer-for note "hi") {note: "hi"}
}

def "test preview marks the choice, the passed-over recommendation, and an own answer" [] {
  let picked = (with-question Q1 {choice: b} | grill questions | where id == Q1 | first | grill preview)
  let lines = ($picked | ansi strip | lines)
  assert ($lines.0 | str starts-with "❓ Q1, round ")
  assert ($lines | any {|l| $l | str starts-with "✅  b)" })
  assert ($lines | any {|l| $l | str starts-with "   *a)" })
  assert ("status: ✅ accepted [b]" in $lines)
  assert str contains $picked $"(ansi green)✅  b\)"
  assert str contains $picked $"(ansi yellow_italic)   *a\)"
  let own = (fixture | grill questions | where id == Q3 | first | grill preview | ansi strip | lines)
  assert ("status: 📝 answered" in $own)
  assert ($own | any {|l| $l | str starts-with "✅ note: " })
}

def "test review keys write the file" [] {
  let f = (scratch)
  let order = (open $f | grill questions | grill review-order)
  # Q6 is first: b is not a rec (ignored), enter accepts a; then Q1 gets superseded; then a note on Q2.
  review ui $f $order | tui debug --keys [b enter down s down tab "type:only users" ctrl+s] | ignore
  let qs = (open $f | grill questions)
  assert equal ($qs | where id == Q6 | first | get choice) a
  assert equal ($qs | where id == Q1 | first | get choice) superseded
  assert equal ($qs | where id == Q2 | first | get note) "only users"
  rm $f
}

def "test review keeps questions appended while open" [] {
  let f = (scratch)
  let order = (open $f | grill questions | grill review-order)
  let ui = (review ui $f $order)
  open $f | merge {Q8: {round: 1, title: "New", body: "b", recommended: a, recs: {a: "x"}}} | to json | save -f $f
  $ui | tui debug --keys [enter] | ignore
  let qs = (open $f | grill questions)
  assert equal ($qs | where id == Q8 | length) 1
  assert equal ($qs | where id == Q6 | first | get choice) a
  rm $f
}

def "test space scrolls the preview and wraps to the top" [] {
  let f = (scratch)
  open $f | merge deep {Q6: {body: (1..20 | each {|n| $"line ($n)" } | str join "\n")}} | to json | save -f $f
  let order = (open $f | grill questions | grill review-order)
  let full = (review rows $f $order | first | get text | lines)
  let once = (review ui $f $order | tui debug --keys [space] | get values.questions.row)
  assert equal $once.scroll 8
  assert equal ($once.text | lines) ($full | skip 8)
  let back = (review ui $f $order | tui debug --keys [space space space space] | get values.questions.row)
  assert equal $back.scroll 0
  assert equal ($back.text | lines) $full
  rm $f
}

def "test a saved layout applies unless --layout names one" [] {
  assert equal (review start-layout auto side 80) side
  assert equal (review start-layout auto null 80) stacked
  assert equal (review start-layout stacked side 200) stacked
}

def "test layout resolves by width" [] {
  assert equal (review resolve-layout auto 80) stacked
  assert equal (review resolve-layout auto 200) side
  assert equal (review resolve-layout side 80) side
  assert equal (review resolve-layout stacked 200) stacked
  assert error { review resolve-layout wide 80 }
}

def "test v asks the loop to switch layout" [] {
  let f = (scratch)
  let order = (open $f | grill questions | grill review-order)
  let side = (review ui $f $order side | tui debug --keys [v])
  assert equal (review next-step $side) {kind: layout}
  assert equal (review other-layout side) stacked
  assert equal (review other-layout stacked) side
  assert equal (review next-step (review ui $f $order side | tui debug --keys [m])) {kind: mouse}
  rm $f
}

def "test enter in the note box asks the loop to save the note" [] {
  let f = (scratch)
  let order = (open $f | grill questions | grill review-order)
  let r = (review ui $f $order stacked | tui debug --keys [tab "type:hi" enter])
  assert equal (review next-step $r) {kind: note, id: Q6, note: hi}
  assert equal (review next-step {action: quit, focused: questions, selected: null, values: {}}) {kind: quit}
  rm $f
}

def "test stacked layout puts the preview under the table" [] {
  let f = (scratch)
  let order = (open $f | grill questions | grill review-order)
  let screen = (review ui $f $order stacked | tui debug --size [80 30] | get screen | lines)
  let table_row = ($screen | enumerate | where {|l| $l.item =~ "Q6" } | first | get index)
  let preview_row = ($screen | enumerate | where {|l| $l.item =~ "preview" } | first | get index)
  assert ($preview_row > $table_row)
  rm $f
}

def "test table rows put the title in the middle and the status on the right" [] {
  let row = ({id: Q12, title: "Use Redis?", shown: superseded} | review row-label 40)
  assert equal ($row | str length) 40
  assert str contains $row "Q12  Use Redis?"
  assert ($row | str ends-with " superseded")
  let long = ({id: Q1, title: ("x" | fill -c x -w 80), shown: a} | review row-label 40)
  assert equal ($long | str length --grapheme-clusters) 40
  assert str contains $long "…"
  assert ($long | str ends-with " a")
  let wide = ({id: Q2, title: ("é" | fill -c é -w 80), shown: a} | review row-label 40)
  assert equal ($wide | str length -g) 40
}

def "test label width follows the layout" [] {
  assert equal (review label-width side 120) 50
  assert equal (review label-width stacked 80) 76
  assert equal (review label-width side 20) 24
}

const SELF = path self

def "test answers hook digests marked session files once" [] {
  let dir = (mktemp -d)
  let f = ($dir | path join docs questioning s.json)
  mkdir ($f | path dirname)
  cp $FIXTURE $f
  cp $FIXTURE ($f | path dirname | path join unmarked.json)
  touch $"($f).done"
  let hook = ($SELF | path dirname | path join answers.nu)
  let out = (do { cd $dir; ^$nu.current-exe $hook })
  let digest = (^$nu.current-exe ($SELF | path dirname | path join digest.nu) $f)
  assert equal $out $"Answers in docs/questioning/s.json:\n($digest)"
  assert equal (do { cd $dir; ^$nu.current-exe $hook }) ""
}

def "test new-round and add-question build a valid session file" [] {
  let f = (mktemp -d | path join docs s.json)
  let dir = ($SELF | path dirname)
  let run = {|script, args| ^$nu.current-exe ($dir | path join $script) $f ...$args | complete }
  assert ((do $run new-round.nu ["store"]).exit_code != 0)
  assert equal (do $run new-round.nu ["store" --topic "Cache layer" --goal "Decide caching."]).stdout "round 1: store\n"
  let body = "Writes go through `src/api/write.ts` (3 nodes).\nCosts $5; it's \"hot\"."
  assert equal (do $run add-question.nu [--title "Use Redis?" --body $body --recommend a "a=Redis" "b=an in-process LRU, size=100"]).stdout "Q1: Use Redis?\n"
  assert equal (do $run new-round.nu ["ttl"]).stdout "round 2: ttl\n"
  do $run add-question.nu [--title "TTL for lists?" --body b --recommend a "a=5m"]
  let doc = (open $f)
  assert equal ($doc | grill validate) []
  assert equal $doc.round {"1": {decides: "store"}, "2": {decides: "ttl"}}
  assert equal $doc.Q1 {round: 1, title: "Use Redis?", body: $body, recommended: a, recs: {a: "Redis", b: "an in-process LRU, size=100"}, choice: "", note: ""}
  assert equal $doc.Q2.round 2
  # a question that would not validate is refused and leaves the file alone
  let bad = (do $run add-question.nu [--title "Compress values?" --body b --recommend c "a=x"])
  assert ($bad.exit_code != 0)
  assert str contains $bad.stdout "Q3: recommended 'c' is not a rec"
  assert ((do $run add-question.nu [--title "Compress values?" --body b --recommend a "no letter"]).exit_code != 0)
  assert equal (open $f) $doc
}

def "test add-question marks a question dropped or overridden" [] {
  let f = (scratch)
  let run = {|args| ^$nu.current-exe ($SELF | path dirname | path join add-question.nu) $f ...$args | complete }
  assert equal (do $run [--id Q6 --dropped "Q3: values are not cached"]).stdout "Q6: dropped\n"
  assert equal (do $run [--id Q2 --overridden-by Q3]).stdout "Q2: overridden_by\n"
  let qs = (open $f | grill questions)
  assert equal ($qs | where id == Q6 | first | get status) dropped
  assert equal ($qs | where id == Q2 | first | get status) overridden
  # Q6 is open, so it cannot be overridden; a mark needs an --id that exists
  let before = (open $f)
  assert ((do $run [--id Q6 --overridden-by Q7]).exit_code != 0)
  assert ((do $run [--dropped "no id"]).exit_code != 0)
  assert ((do $run [--id Q99 --dropped "no such question"]).exit_code != 0)
  assert equal (open $f) $before
}

def "test add-round adds a round of questions from stdin in one call" [] {
  let f = (mktemp -d | path join docs s.json)
  let run = {|input, args| $input | ^$nu.current-exe ($SELF | path dirname | path join add-round.nu) $f ...$args | complete }
  let body = "Writes go through `src/api/write.ts`.\nCosts $5; it's \"hot\"."
  let one = [{title: "Use Redis?", body: $body, recommended: a, recs: {a: "Redis", b: "an in-process LRU"}} {title: "TTL for lists?", body: b, recommended: a, recs: {a: "5m"}}]
  assert ((do $run ($one | to json) ["store"]).exit_code != 0)
  assert equal (do $run ($one | to json) ["store" --topic "Cache layer" --goal "Decide caching."]).stdout "round 1: Q1-Q2\n"
  assert equal (do $run ([{title: "Compress values?", body: b, recommended: a, recs: {a: "gzip"}, choice: a}] | reject choice | to json) ["compression"]).stdout "round 2: Q3-Q3\n"
  let doc = (open $f)
  assert equal ($doc | grill validate) []
  assert equal $doc.round {"1": {decides: "store"}, "2": {decides: "compression"}}
  assert equal $doc.Q1 {round: 1, title: "Use Redis?", body: $body, recommended: a, recs: {a: "Redis", b: "an in-process LRU"}, choice: "", note: ""}
  assert equal $doc.Q3.round 2
  # bad input is refused whole and leaves the file alone: broken JSON, an unknown field, a question that does not validate
  let broken = (do $run '[{"title": "x" "body": "b"}]' ["r"])
  assert ($broken.exit_code != 0)
  assert str contains $broken.stdout "stdin is not valid JSON"
  let unknown = (do $run ([{title: "Shard keys?", body: b, recommend: a, recs: {a: "x"}}] | to json) ["r"])
  assert str contains $unknown.stdout "unknown question fields: recommend"
  let invalid = (do $run ([{title: "Shard keys?", body: b, recommended: a, recs: {a: "x"}} {title: "Warm the cache?", body: b, recommended: c, recs: {a: "x"}}] | to json) ["r"])
  assert ($invalid.exit_code != 0)
  assert str contains $invalid.stdout "Q5: recommended 'c' is not a rec"
  assert ((do $run "" ["r"]).exit_code != 0)
  assert equal (open $f) $doc
}

def main [] {
  let tests = (scope commands | where name starts-with "test " | get name)
  let failures = ($tests | each {|t|
    let r = (^$nu.current-exe -c $"source '($SELF)'; ($t)" | complete)
    if $r.exit_code == 0 { print $"ok   ($t)"; null } else { print $"FAIL ($t)\n($r.stderr)"; $t }
  } | compact)
  if not ($failures | is-empty) { exit 1 }
}
