# Backup remote over SSH (`EA790/-`)

The workspace pushes the project to a private backup repository at
`github.com/EA790/-` using a dedicated **ed25519 deploy key**. Only the public half is
kept in this repository ([`docs/velocity_backup_deploy.pub`](velocity_backup_deploy.pub));
the private key (`~/.ssh/velocity_backup_deploy`) must never be committed, copied into the
project folder or pasted into a chat — GitHub push protection blocks private keys and a
leaked key would expose write access to the backup.

## 1. Create the key pair (once per machine / workspace)

```sh
mkdir -p ~/.ssh && chmod 700 ~/.ssh
ssh-keygen -t ed25519 -C "velocity-backup" -f ~/.ssh/velocity_backup_deploy -N ""
chmod 600 ~/.ssh/velocity_backup_deploy
cat ~/.ssh/velocity_backup_deploy.pub
```

In the backup repo on GitHub: **Settings → Deploy keys → Add deploy key**, paste the
**public** key and tick **Allow write access**.

For reference, the public key that is already authorised for this workspace is:

```
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID890pDthInJmrBWveoV0VqXv9bZd6N4ypAVaaXoLQAK velocity-backup
```

## 2. SSH alias

Add this block to `~/.ssh/config` (`chmod 600 ~/.ssh/config`):

```
Host github-velocity-backup
    HostName github.com
    User git
    IdentityFile ~/.ssh/velocity_backup_deploy
    IdentitiesOnly yes
```

`IdentitiesOnly yes` makes sure only this deploy key is offered for the alias, so the
key never clashes with a personal GitHub account key.

## 3. Remote URL

```sh
git remote add backup git@github-velocity-backup:EA790/-.git   # first time
git remote set-url backup git@github-velocity-backup:EA790/-.git   # if it already exists
git remote -v
```

## 4. Test and push

```sh
ssh -T git@github-velocity-backup        # expect: Hi EA790/-! You've successfully authenticated...
git push backup HEAD                      # push the current branch
git push -u backup HEAD                   # ...and let main track backup/main
git ls-remote backup                      # confirm what the remote has
```

If the push is rejected because the remote has commits you don't have locally, fetch and
merge first — do not force-push the backup:

```sh
git fetch backup
git merge --allow-unrelated-histories backup/main
```

## What is never committed

- `~/.ssh/velocity_backup_deploy` (private key) and `~/.ssh/config` — they live outside the
  project folder, so they are not part of the workspace's automatic project backup and
  must be recreated if the workspace is recycled (steps 1–3 above).
- Android keystores (`*.keystore`, `*.jks`), `keystore.properties` and `build/` — ignored in
  `.gitignore`.
