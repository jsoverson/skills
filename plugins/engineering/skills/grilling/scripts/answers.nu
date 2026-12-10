#!/usr/bin/env nu

# UserPromptSubmit hook (hooks/hooks.json). Prints the digest of each session file review.nu has
# quit on since the last prompt, so the answers arrive with the user's next message.
use grill.nu

def main [] {
  for marker in (glob docs/questioning/*.done) {
    let file = ($marker | str replace -r '\.done$' '')
    print $"Answers in ($file | path relative-to $env.PWD):"
    open $file | grill digest | print
    rm $marker
  }
}
