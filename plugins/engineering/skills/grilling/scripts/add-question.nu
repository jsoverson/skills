#!/usr/bin/env nu

# Add a question to a grilling session file, or with --dropped or --overridden-by mark one already
# in it. Nothing is written when the result would not validate.
use grill.nu

# Save the session, or print its validation errors and exit 1.
def save-valid [file: path]: record -> nothing {
  let doc = $in
  let errors = ($doc | grill validate)
  if not ($errors | is-empty) {
    $errors | each {|e| print $e } | ignore
    exit 1
  }
  $doc | to json --indent 2 | save -f $file
}

def main [
  file: path
  ...recs: string        # the recommendations, each `letter=text`: a=Redis "b=In-process LRU"
  --title: string
  --body: string
  --recommend: string    # the letter of the rec you favour
  --round: int           # default: the latest round
  --id: string           # default: the next id; with --dropped or --overridden-by, the question to mark
  --replaces: string     # the id of the reask question this one rewords
  --dropped: string      # why an answer made the open question --id moot
  --overridden-by: string  # the id of the later question whose answer reverses the answered question --id
] {
  let doc = (open $file)
  let marks = ([[field value]; [dropped $dropped] [overridden_by $overridden_by]] | where value != null
    | reduce --fold {} {|m, acc| $acc | insert $m.field $m.value })
  if not ($marks | is-empty) {
    if $id == null or $id not-in ($doc | columns) {
      error make {msg: "--dropped and --overridden-by mark a question already in the file: name it with --id"}
    }
    $doc | merge deep {$id: $marks} | save-valid $file
    print $"($id): ($marks | columns | str join ', ')"
    return
  }
  let id = ($id | default ($doc | grill next-id))
  let pairs = ($recs | parse --regex '(?s)^(?<letter>[^=]+)=(?<text>.*)$')
  if ($pairs | length) != ($recs | length) {
    error make {msg: "each rec is letter=text, for example a=Redis"}
  }
  let question = ({
    round: ($round | default ($doc | grill latest-round))
    title: $title
    body: $body
    recommended: $recommend
    recs: ($pairs | reduce --fold {} {|r, acc| $acc | insert $r.letter $r.text })
    choice: ""
    note: ""
  } | merge (if $replaces == null { {} } else { {replaces: $replaces} }))
  $doc | insert $id $question | save-valid $file
  print $"($id): ($title)"
}
