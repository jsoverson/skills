#!/usr/bin/env nu

# Start a round in a grilling session file. The first round creates the file.
use grill.nu

def main [
  file: path
  decides: string    # what the round decides
  --topic: string    # with --goal, for the first round
  --goal: string
] {
  let doc = (if ($file | path exists) {
    open $file
  } else if $topic == null or $goal == null {
    error make {msg: $"($file) does not exist yet: pass --topic and --goal to create it"}
  } else {
    mkdir ($file | path dirname)
    {topic: $topic, goal: $goal}
  })
  let next = ($doc | grill add-round $decides)
  $next | to json --indent 2 | save -f $file
  print $"round ($next | grill latest-round): ($decides)"
}
