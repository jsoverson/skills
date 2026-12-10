---
name: grilling
description: Grill the user relentlessly about a plan, decision, or idea. Use when the user wants to stress-test their thinking, or uses any 'grill' trigger phrases.
---

Interview the user relentlessly until you reach a shared understanding. Map this as a **design tree**: every decision branches into the decisions that hang off it.

Work the tree in **rounds**. The **frontier** is every decision whose prerequisites are already settled: the questions you can ask _now_ without guessing at answers you haven't heard yet. Ask the whole frontier in one round, each question with lettered recommendations and the one you favour. Then wait for the user's answers before the next round.

## Each round

1. Add the round in one call: what it decides as an argument, and its questions as a JSON array on stdin. On the first round add `--topic` and `--goal`, which creates the file and its directory:
   ```
   nu <skill-dir>/scripts/add-round.nu <file> "cache store and invalidation" --topic "Cache layer" --goal "Decide how the API caches responses." <<'EOF'
   [
   {"title": "Use Redis as the cache store?", "body": "Facts behind the question, with file paths, so the file makes sense on its own later.", "recommended": "a", "recs": {"a": "Redis", "b": "In-process LRU"}}
   ]
   EOF
   ```
   The script numbers the questions in order and prints their ids. A round that would not validate is not added; the script prints why.
2. Reply with only the file path, the number of new questions, and the command that opens the answering UI, with absolute paths, for the user to run in their own terminal:
   `nu <skill-dir>/scripts/review.nu <file>`
   Then stop until the user replies.
3. When the user replies that they are done and have answered the questions, run `nu <skill-dir>/scripts/digest.nu <file>` to retrieve the answers.

## The frontier

Each round the user answers reshapes the tree: settled decisions push the frontier outward and unblock questions that depended on them. Recompute the frontier and ask the next round. A question whose answer depends on another question still open in this round belongs to a _later_ round, not this one.

Finding _facts_ is your job, never the user's. When a frontier question needs a fact from the environment (filesystem, tools, etc.), dispatch a sub-agent to find it; don't ask the user for anything you could look up yourself. Don't block on it: a running exploration is an unsettled prerequisite, so only the questions downstream of it wait for the sub-agent to report; ask the rest of the frontier now. The _decisions_ are the user's: put each to them and wait.

The session is done when the frontier is empty: every branch of the design tree visited, nothing left silently assumed. Do not act on it until the user confirms you have reached a shared understanding.
