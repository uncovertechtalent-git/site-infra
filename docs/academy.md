# The Academy's server

One small server at AWS in Frankfurt for one Node app with one SQLite file. The stack is `live/academy`, the module `modules/academy-server`. The operator applies it by hand; CI validates and tests it.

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
| `academy-github-packer` | the main branch of the app's repository | add packages |
| `academy-github-release` | the `academy-production` environment of this repository, which has a required reviewer | run the release command on this server and read its state |

No role can overwrite or delete in either bucket. The bucket policy refuses an upload to a name that exists, whoever sends it.

## A new version

1. The app's main branch passes its tests. The packing job adds `packages/<commit>.tar.gz` and `packages/<commit>.sha256` to the package bucket.
2. The owner starts the workflow "Academy release" with the commit id and approves it.
3. The server fetches the package and compares the checksum, makes a backup, switches over, and asks the health address. If the new version does not answer within 30 seconds, the version before goes live again and the workflow fails.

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

Session logging stays off in the Session Manager preferences: a password or the second factor would end up in the log.

## Apply

Settings are in `~/.config/site-infra/academy.tfvars` on the operator host (`live/academy/variables.tf` lists them). The environment `academy-production`, with its required reviewer and limited to `main`, exists before the first apply, because the release role trusts it by name.

```bash
scripts/tf.sh bootstrap plan
scripts/tf.sh bootstrap apply
scripts/role-boundaries.sh
scripts/tf.sh academy plan
scripts/tf.sh academy apply
```

A change to the setup or to a setting builds the machine again: the plan shows one instance replaced and the data disk kept. The address stays the same. The site is away for a few minutes, and the version that ran before starts by itself.

Before the machine is replaced, run `sudo academy backup`.
