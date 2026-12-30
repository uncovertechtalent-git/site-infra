# ADR-0003: An account of its own for the Academy, with guard rails from above

- Status: accepted
- Date: 2026-12-30
- Decider: Stefan Coetzee

## Context

The Academy runs on one small server with one database, and that database holds the data of learners. The rest of this repository serves static sites, where everything stored is meant to be public. Learner data needs a boundary that a mistake elsewhere cannot cross, and backups that survive a mistake or a hijacked sign-in.

## Decision

- **An account of its own, under an empty top account.** An AWS organisation with a new top account that holds no workload: the organisation, the guard rails, the log, and the access rights, nothing else. The Academy's account is a member. The pipeline of this repository has no role in either ([ADR-0001](0001-keyless-ci-on-github-hosted-runners.md)); the operator applies both by hand, in a sign-in that the owner approves.
- **Guard rails as a list of what is allowed.** The account may use the services on a short list, in one region. A service that is not on the list cannot be switched on, so a new AWS service is closed until somebody adds it. On top of the list: no user, no stored key, no copy of the disk, no public bucket, and a log that stays on. The rules bind the account's administrator and its root user, and only the top account can lift them.
- **Rules for callers from outside.** The policies above bind the account's own principals only. A second kind guards its roles and buckets: principals of other accounts and requests without a sign-in are refused, and of all callers with a token of GitHub only the packing job and the release get in.
- **Backups that nobody in the account deletes.** The server can add a backup and can neither read, replace, nor delete one. Files expire after 28 days, and until then nobody in the account can delete them or change the rules of their bucket. The owner can lift that from the top account, for example when a person's data has to go early.

[docs/academy.md](../academy.md) lists each rule and from when it holds.

## Rejected

- **An existing account as the top account.** The guard rails do not bind the top account itself, so it should hold nothing worth protecting, and an existing account has workloads and keys.
- **An own encryption key for the data disk.** Whoever is in an approved sign-in for changes can open a window on the server and read the live data there, whichever key the disk has. The other use of an own key, control over copies of the disk, is covered by the rule that there are none.
- **A rule against writing to buckets of other accounts.** The same person who can read the live data on the server can send it anywhere over the internet, so the rule would close one way of many. It would also need exceptions for the buckets that AWS itself uses for package updates and Systems Manager.

## Consequences

- **An accepted limit:** an approved sign-in for changes can read the learners' data and can send it out. The controls are in front of it: the owner approves each such sign-in, it lasts an hour, and there is no stored key that could stand in for it.
- A change to a guard rail or to the rules of the backup bucket takes a sign-in to the top account. That is slower, and the point of it.
- A new AWS service for the Academy needs a change to the list first.
- Two accounts to look after. The Academy's has no root password; the top account's root user is the one to protect.
