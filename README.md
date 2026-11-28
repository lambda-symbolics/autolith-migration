# Autolith migration

Register saved conversations as world channels after upgrading past the old session-to-channel migration or copying conversations from another installation. Run this script once in the Autolith 0.72.0 Lisp REPL. It uses that release's internal storage API.

Back up your Autolith data directory. Use an idle Autolith session and pause work in other sessions that share the same data directory. Clone this repository, then load the script by its absolute path:

```lisp
(load #P"/absolute/path/to/autolith-migration/migrate.lisp")
(autolith-migration:migrate)
```

The first call to `migrate` reports each conversation's status without writing channel or conversation records. Check the `:would-register` rows and their workspaces. To register them, run:

```lisp
(autolith-migration:migrate :apply t)
```

Each registration uses the saved conversation ID, original absolute workspace, title, and model settings. A child is registered only after its parent has a world channel with an agent. Existing channels, deleted IDs, inbox histories, and conversations without a usable workspace are skipped. The report also identifies unreadable histories and missing or cyclic parent links. Moved directories keep the saved absolute path.

Autolith's normal startup handles the older UUID-to-conversation-ID upgrade. This script reports any files still stored under noncanonical IDs as `:unsupported-id`. It does not rename them or rewrite existing conversation histories.

The script uses the active application's configuration. Pass `:configuration` to work with a different Autolith configuration, such as a copy of your data. An interrupted apply can be rerun. Registrations already written are reported as `:already-registered`.

## Test

In an SBCL REPL with the `autolith` 0.72.0 ASDF system loaded, run:

```lisp
(load #P"/absolute/path/to/autolith-migration/test.lisp")
(autolith-migration::test-migration #P"/absolute/path/to/unused-test-directory/")
```

Use a path that does not exist. The test creates disposable fixtures there.
