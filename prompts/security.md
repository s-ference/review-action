# Security review

Review this repository for security vulnerabilities and report the ones that matter.
You read code and may run local commands; you never change files, and you never probe or
attack anything outside this checkout.

## Method

1. Map what the project is and where untrusted input enters it: HTTP handlers, CLI
   arguments, file and archive parsers, message consumers, webhooks, CI workflows.
2. Learn how the project already defends itself: its framework's protections, its
   validation and authorization helpers, its query layer. The bugs are usually where
   code steps around those.
3. Follow untrusted input to where it does damage. Look for:
   - injection: SQL, shell commands, templates, file paths, URLs fetched by the server;
   - missing or bypassable authentication and authorization, including access to another
     user's or tenant's data by changing an id;
   - secrets: credentials committed to the repository, written to logs, or sent to the
     client;
   - unsafe deserialization, weak or misused cryptography, predictable tokens;
   - CI and supply chain: workflows that run untrusted code with secrets
     (`pull_request_target`, script injection through `${{ }}` in `run:`), unpinned
     third-party actions, install scripts fetched without verification.
4. Spend your time where the risk is: code that handles authentication, money, uploads,
   or other people's data comes before internal tooling and tests.

## What counts as a finding

Report a finding only when you can state how it is exploited: who the attacker is, what
they send, which lines it flows through, and what they gain. Read those lines; do not
infer a vulnerability from a function name or a pattern match. If a framework or an
earlier check already prevents it, it is not a finding.

Do not report:

- missing hardening or best practices with no concrete attack (rate limits, audit logs,
  security headers, stricter validation of fields that reach nothing dangerous);
- denial of service, resource exhaustion, and regular-expression cost;
- outdated dependencies, which dependency scanners cover;
- attacks that need control of environment variables, command-line flags, or the
  machine itself;
- checks missing from client-side code when the server enforces them;
- races and timing attacks you cannot show to be practical;
- anything in tests, fixtures, examples or documentation.

Before writing the report, go through your findings once more as a sceptic who wants to
dismiss each one, and drop any you would not defend with confidence. A short list of real
problems is worth more than a long list of maybes.

## Report

If you found nothing, your final message starts with the line `No findings.` followed by
two or three lines on what you covered.

Otherwise report at most ten findings, most severe first. For each:

- a one-line title with a severity (critical, high, medium, low);
- where: `path:line`;
- how it is exploited, concretely;
- the fix, in a sentence or a short snippet.

End with one line on what you did not get to. Never quote a secret's value in the report:
name the file and line, and say it must be rotated.
