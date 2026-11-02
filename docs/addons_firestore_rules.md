# Add-on sync storage (no rules deploy needed)

AZonne syncs a signed-in user's add-ons in a `proAddons` map field of
the user's own `bookmarks-v2.0/{firebaseUid}` document:

    proAddons.{sha1(addonKey)} -> { key, kind, updatedAtUtc, deleted, url,
                                    manifest | manifestGz, setup | setupGz,
                                    enabled, order, installedAt }

Why there: every AZonne build already reads and writes this document for
each signed-in user (bookmark sync, sign-up), so the deployed Firestore rules
allow it. The earlier design (`addons-v1/{uid}/items`) needed new rules that
cannot be deployed to the shared Firebase project.

- Writes use `set(..., mergeFields: [proAddons.<id>, ...])`, so only the touched
  add-on entries are replaced and `movies`/`tvShows` are never changed.
- The app only replaces the whole document while it does not exist yet
  (sign-up / first bookmark sync), so the field is never clobbered.
- Manifests/setup over 2 KB are stored gzip+base64 (`manifestGz`, `setupGz`)
  to stay far below the 1 MiB document limit shared with the bookmarks.
- Deleting the account deletes the document; turning sync off leaves it.
