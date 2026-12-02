# My Rule Overrides

<!--
Your personal review rules. They override the team rules (.review-deploy/rules.md) in your reviews only.
Keep this file out of source control so your teammates' reviews are unaffected.
Text inside these comment markers is ignored.

There are two ways to override:

1. Replace a whole section. Use the same heading as a section in the team rules file.
   Numbering and punctuation are ignored, so "## Naming & structure" replaces "## Part 3 — Naming & structure".
   Everything under your heading replaces that section. A heading with nothing under it removes the section.

2. Add or change individual rules. Write them above your first section heading, or under a heading that doesn't
   match a team section (for example "## Other overrides"). Where one conflicts with a team rule, yours wins,
   and Claude won't report violations of the team rule it replaces.
   Anything below a matching heading belongs to that section, up to the next heading.

Example:

- System.debug is allowed in test classes.

## Naming & structure
- Apex classes use PascalCase with a functional suffix: AccountService, AccountSelector, AccountTriggerHandler.
- LWC folders use camelCase with no namespace prefix.
-->


## My naming overrides
- Apex classes use PascalCase with a functional suffix: AccountService, AccountSelector.
- LWC folders use camelCase with no namespace prefix.
- No coding issue regarding system.debug.

## Severity rules
- [critical | security] Hard-coded password, token or API key
- [low | naming] Variable name that doesn't follow camelCase