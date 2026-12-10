---
name: comment-cull
description: Use when you need to review code comments
---

Review code comments or comment proposals according to the guidelines below.

## Rationale

Code comments often become outdated, misleading, or serve as a crutch for unclear code. A comment survives when it meets a keep criterion. Inline comments rarely do, doc comments on public items often do.

## Review Scope

Use the caller's files or diff. Otherwise use the current diff against the base branch, default `main`, including the working tree.

## Keep a comment if

- The comment documents non-obvious behavior forced by an external dependency, reported issue, platform, vendor, or protocol we cannot reshape.
- The comment suppresses a linter or compiler warning, and the suppression is justified by a compelling edge case or faulty rule.
- The comment adds a link to an RFC, github issue, jira issue, or documentation that should be referenced in the future.
- The comment is a doc comment on a public item and states a fact its signature cannot: what `None`, an empty result, or each error means; units; ownership; ordering. Judge it against the signature, since a caller reads the docs and not the body.
- The comment is text the program emits or a tool consumes: CLI help, generated docs, a doctest.

## Critical law

A comment says what the code cannot. An inline comment that restates the lines beside it is deleted; a doc comment that restates only its signature is deleted.

## Required Audit Steps

Give each comment in the diff exactly one verdict:

- **Delete**: it meets no keep criterion. Before deleting, check whether a rename or a clearer expression carries its meaning; make that change, then delete.
- **Keep whole**: it meets a keep criterion and passes the cold-reader test. Leave every word.
- **Rewrite**: it meets a keep criterion and fails the cold-reader test. Rewrite it to pass. A rewrite carries every fact of the original; length is not a measure.

Done when every comment in the diff has a verdict and every surviving comment passes the cold-reader test.

## Cold-reader test

A surviving comment passes when a reader who sees only this item and its signature understands it:

- It names concrete cases ("`None` when the tag does not exist or points at a single image") over abstract purpose ("`None` when the build replaces it").
- Every noun in it is visible at this site: a parameter, a field, a type, or a term from the project glossary. It describes this item, in this item's terms, and leaves callers out.
- Each sentence has an actor and an active verb.
