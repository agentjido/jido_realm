# Security Policy

## Supported Versions

Jido Realm is not yet published on Hex. Security fixes go to the `main`
branch. Install from GitHub pinned to a commit, and move the pin to the
commit that contains a fix. Published security advisories identify the
affected commits and the commit that contains the fix.

See the list of
[published security advisories](https://github.com/agentjido/jido_realm/security/advisories).

## Report a Vulnerability

Report a suspected vulnerability with
[GitHub private vulnerability reporting](https://github.com/agentjido/jido_realm/security/advisories/new).

Do not report a vulnerability in a public issue, discussion, or pull request.

Include this information when possible:

- A clear description of the vulnerability
- The affected commits
- Reproduction steps or a proof of concept
- The affected files or functions, and the provider or runner involved
- The possible confidentiality, integrity, or availability impact, such as an
  agent escaping its Realm root, running a program without a grant, or
  reaching the network from a runner that should block it
- Known workarounds or a proposed fix
- Whether you shared the information with another party
- Whether you want public credit

Do not include real API keys, Sprite tokens, access tokens, private files, or
user data.

## What to Expect

We aim to acknowledge a report within two business days. We will assess its
scope and severity, keep the reporter informed of important changes, and
develop and test a fix in private.

We use coordinated vulnerability disclosure. We will agree on a public
disclosure date with the reporter and other coordinators. The date can depend
on severity, active exploitation, fix complexity, and downstream risk.

We will give public credit when the reporter requests it.

## Research Guidelines

Make a good-faith effort to:

- Avoid privacy violations
- Avoid service disruption or data destruction
- Access only the data that is necessary to demonstrate the vulnerability
- Keep vulnerability details private during the coordinated disclosure

We will not start legal action for good-faith security research that follows
this policy.

This project does not operate a bug bounty program or promise payment for
reports.
