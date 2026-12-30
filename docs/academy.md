# The Academy's server

One small server at AWS in Frankfurt for one Node app with one SQLite file. The stack is `live/academy`, the module `modules/academy-server`. It runs in an AWS account of its own (see "Accounts"). The operator applies it by hand; CI validates and tests it.

## What it is

| Part | How |
|---|---|
| Machine | EC2 t4g.micro (ARM), Ubuntu 26.04, CPU credits on "standard" |
| Way in for visitors | Ports 80 and 443. Caddy does HTTPS for one host name and passes requests to the app on the local machine. Other names get no answer |
| Way in for operators | Session Manager. No SSH, no open port, no stored key |
| App | Its own user, a read-only system around it, and no way to the metadata address where the server's role is |
| Disks | A system disk that can be built again, and a data disk with the database, the certificates, and the installed versions. Both encrypted, no snapshots |
| Updates | Ubuntu, Node, and Caddy install theirs every day from their package sources. A restart, when one is needed, happens at 02:30 UTC |
| Logs | On the server only, about a week. Visitor addresses are cut to their network, and cookies and browser details are left out |

## Roles

| Role | Trusted by | May |
|---|---|---|
| `academy-server` | the machine | be managed by Systems Manager, read packages, add backups |
| `academy-github-packing` | the main branch of the app's repository | add packages |
| `academy-github-release` | the `academy-production` environment of this repository, which has a required reviewer | run the release command on this server and read its state |

None of these roles can overwrite or delete in either bucket. The bucket policy refuses an upload to a name that exists, whoever sends it.

## A new version

1. The app's main branch passes its tests. The packing job adds `packages/<commit>.tar.gz` and `packages/<commit>.sha256` to the package bucket.
2. The owner starts the workflow "Academy release" with the commit id and approves it.
3. The server fetches the package and compares the checksum, makes a backup, switches over, and asks the health address. If the new version does not answer within a minute, the version before goes live again and the workflow fails.

Switching back does not undo a change to the database. The backup from step 3 is for that.

To go back to an earlier version by hand, start the workflow with its commit id.

## Backups

Every night at about 01:30 UTC, and before every release: a copy made with SQLite's own function, checked for damage, encrypted with [age](https://age-encryption.org) on the server, and added to the backup bucket. Backups expire after 28 days. The list of removed ids goes the same way whenever it changes.

The server holds the public half of the key only. The owner holds the private half.

### Restore

On another machine, with the private key in a file `key.txt` that is deleted afterwards:

1. Download the newest file under `database/` and the newest under `removed/`.
2. Open both:

   ```bash
   age --decrypt --identity key.txt --output academy.db <file>.db.age
   age --decrypt --identity key.txt --output removed-ids <file>.age
   ```

3. Check the database: `sqlite3 academy.db 'pragma integrity_check'` answers `ok`.
4. Apply the list of removed ids with the app's command before anybody can log in.
5. On the server: stop the app, put the file in place as `/srv/academy/data/academy.db` for the user `academy` with mode 600, remove `academy.db-wal` and `academy.db-shm`, and start the app.

## Operator commands

In a Session Manager session on the server:

| Command | Does |
|---|---|
| `sudo academy status` | shows what runs, which version, and the last backup |
| `sudo academy backup` | makes a backup now |
| `sudo academy mail-password` | asks for the mailbox password without showing it |
| `sudo academy founder` | makes the founder account |
| `sudo academy second-factor` | sets up the founder's second factor |

Nothing typed in a window is recorded: a password or the second factor would end up in the log. `live/academy-base` sets that.

## Accounts

The Academy has an AWS account of its own, inside an organisation whose top account holds no workload. The reasons are in [ADR-0003](adr/0003-an-account-of-its-own-for-the-academy.md).

| Account | Holds | Stacks |
|---|---|---|
| Top account | the organisation, the guard rails, the log of sign-ins and changes, the access rights | `live/organization` |
| Academy | the server, its packages, its backups | `live/academy-base`, then `live/academy` |

No role of the Terraform pipeline exists in these accounts. CI validates and tests the three stacks and never plans them. GitHub is trusted for two things only, the packing job and the release (see "Roles").

### Who signs in

Through AWS IAM Identity Center, with a passkey. There are no users, no access keys, and no root password in the Academy's account. The profile for changes is signed in to only when the owner approves it, and signed out afterwards.

| Sign-in | May |
|---|---|
| `AcademyChange` | change the account, inside the guard rails. The owner approves each sign-in in the browser |
| `AcademyRead` | read the configuration and the Terraform state, for plans and checks. Refused every backup file |

The rights end after an hour. The sign-in behind them is set to an hour too (Identity Center, Settings, Authentication, Session duration), and a Session Manager window closes after an hour or 15 quiet minutes.

### Guard rails

Policies of the organisation on the Academy's account. They bind its administrator and its root user as well. Only the top account can lift them. AWS's own service-linked roles are not bound, which is why the account may use only a short list of services.

| Rule | From |
|---|---|
| One region, apart from the services that AWS runs for all regions | the first day |
| Only the services that the server needs | the first day |
| No user, no access key, no password | the first day |
| No copy of the disk: no snapshot, no image, no copied volume, no export | the first day |
| No public bucket: the organisation sets the block for every bucket, and nobody in the account can lift it | the first day |
| GitHub's tokens: only the packing job and the release get in, whatever a role says about whom it trusts | the first day |
| The log of sign-ins and changes stays on | the first day |
| The account stays in the organisation | the first day |
| Nobody deletes a backup file, changes the rules of the backup bucket, or touches the public access block of any bucket | the first apply of the server (`backups_locked`) |
| The admin role that AWS makes by itself does nothing, and no other account takes over a role or reads a bucket | the end of the set-up (`set_up_done`), and it stays on |

The rule about the disk closes copies of it. Whoever is in an approved sign-in for changes can open a window on the server and read the live data there.

"No other account reads a bucket" covers requests without any sign-in too: AWS gives them the account name `anonymous`, which is not the Academy's number. That is a second lock behind the public access block.

While `backups_locked` or `set_up_done` is off, every plan and every apply of `live/organization` ends with a warning that says so.

The log records sign-ins and changes for a year. Reading a single file and typing in a window on the server are not in it.

A backup file can therefore not be deleted early from within the account. The owner lifts the rule from the top account when it has to be.

### The way back

If the everyday sign-in fails, or a repair needs the automatic admin role:

1. Sign in to the top account and apply `live/organization` with `set_up_done = false`. The plan warns from now on.
2. Repair. The automatic role works again if it still exists. If it was deleted, a new sign-in is assigned from Identity Center in the top account; that needs nothing in the Academy's account.
3. Apply `live/organization` with `set_up_done = true`, and see that the warning is gone.

The rules from the first day and the lock on the backups stay on all the while.

## Apply

Each of the three stacks needs four files in the operator's configuration folder:

| File | Holds |
|---|---|
| `<stack>.tfvars` | its variables (`live/<stack>/variables.tf` lists them) |
| `<stack>.backend.hcl` | its state bucket |
| `<stack>.plan.profile` | name of the AWS profile that reads |
| `<stack>.apply.profile` | name of the AWS profile that changes, approved by the owner |

`scripts/tf.sh` refuses to run without them, ignores keys in the environment, and checks the account number before it touches a state. It refuses `organization` on the operator host: the top account is signed in to from another machine.

The GitHub environment `academy-production`, with its required reviewer and limited to `main`, exists before the first apply of the server, because the release role trusts it by name.

The first time, in this order:

1. **By hand in the top account.** Create the organisation in the console. Switch on Identity Center in the region of the server. In its settings: a second factor at every sign-in, passkeys and security keys only, session duration one hour. Make three users: one for the top account, with full rights for one hour, and the two of the Academy's account.
2. **`live/organization`,** with both switches off. `github_subjects` are the two callers from "Roles" with GitHub's fixed ids; `live/academy` puts out the same two later, to compare. Its state bucket is made by hand first: private, versioned, encrypted. The plan must not take away a trusted service that the console switched on; add it to the list in the module if it does.
3. **`live/academy-base`,** through the automatic admin role. Its bucket holds its own state, so the first run uses local state:

   ```bash
   export AWS_PROFILE=<profile of the automatic role>
   conf=~/.config/site-infra
   cd live/academy-base
   printf 'terraform {\n  backend "local" {}\n}\n' > backend_override.tf
   terraform init && terraform apply -var-file=$conf/academy-base.tfvars
   rm backend_override.tf
   terraform init -migrate-state -backend-config=$conf/academy-base.backend.hcl
   ```

4. **Try both sign-ins,** then `live/organization` with `set_up_done = true`. Delete the automatic admin role, set `automatic_role_exists = false`, and apply `live/academy-base`.
5. **Try each guard rail** in the Academy's account: another region, another service, an access key, a snapshot, the log, the account's public access block, a role that trusts another account, a role that trusts another repository.
6. **`live/academy`,** the server.
7. **`live/organization`** with `backups_locked = true`. Try to delete a backup file, to change the expiry, and to lift a bucket's public access block.
8. **Before the first learner:** `backups_locked` and `set_up_done` are both on, and the plan of `live/organization` shows no warning.

```bash
scripts/tf.sh academy plan
scripts/tf.sh academy apply
```

A change to the rules of the backup bucket goes through the top account: `backups_locked = false`, the change, then `true` again. The other rules stay on meanwhile.

A change to the setup or to a setting builds the machine again: the plan shows one instance replaced and the data disk kept. The address stays the same. The site is away for a few minutes, and the version that ran before starts by itself.

Before the machine is replaced, run `sudo academy backup`.

Once a month:

- Plan `live/organization`. It shows no change and no warning, so both switches are on.
- List the backup bucket and see that nothing is older than 30 days. AWS deletes expired files with a delay and names no latest time.
