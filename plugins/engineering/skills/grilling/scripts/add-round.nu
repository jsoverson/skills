# Add a whole round to a grilling session file: the round, and its questions read from stdin as a
# JSON array. The first round creates the file. Nothing is written unless the result validates.
use grill.nu

const FIELDS = [title body recommended recs replaces]
const SHAPE = 'a JSON array of questions, each {"title": "...", "body": "...", "recommended": "a", "recs": {"a": "...", "b": "..."}}'

def fail [msg: string] {
  print $msg
  exit 1
}

def main [
  file: path
  decides: string    # what the round decides
  --topic: string    # with --goal, for the first round
  --goal: string
] {
  let items = (try { open --raw /dev/stdin | from json --strict } catch {|e| fail $"stdin is not valid JSON: ($e.msg)\nExpected ($SHAPE)" })
  if ($items | describe) !~ '^(list|table)' or ($items | is-empty) or ($items | any {|i| ($i | describe) !~ '^record' }) {
    fail $"stdin must be ($SHAPE)"
  }
  let unknown = ($items | each {|i| $i | columns } | flatten | uniq | where {|k| $k not-in $FIELDS })
  if not ($unknown | is-empty) {
    fail $"unknown question fields: ($unknown | str join ', '). The fields are: ($FIELDS | str join ', ')"
  }
  let doc = (if ($file | path exists) {
    open $file
  } else if $topic == null or $goal == null {
    fail $"($file) does not exist yet: pass --topic and --goal to create it"
  } else {
    {topic: $topic, goal: $goal}
  })
  let before = ($doc | grill questions | length)
  let round = (($doc | grill latest-round) + 1)
  let next = ($doc | grill add-round $decides | grill add-questions $round $items)
  let errors = ($next | grill validate)
  if not ($errors | is-empty) {
    fail ($errors | str join "\n")
  }
  mkdir ($file | path dirname)
  $next | to json --indent 2 | save -f $file
  print $"round ($round): Q($before + 1)-Q($before + ($items | length))"
}
