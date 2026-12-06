# Import into a new material folder stalls

Artifact-Version: 1

## Executive summary

A valid import destination could pass review and then fail because its directory did not exist. The confirmation remained visible while the error competed with an earlier undo message.

## Summary

A learner importing lecture files into a new named folder could not finish the operation from the foreground banner. Creating the same folder beforehand changed the outcome.

## Timeline

- On 2026-12-06 a local study workflow exposed the difference between existing and new destination folders.
- An isolated nested-folder import reproduced the missing-directory case and supplied the regression fixture.

## Root cause

The staging check validated a relative name. The writer then required every component to exist. Directory creation and the import receipt had separate ownership, so simply creating directories on failure would also leave undo incomplete.

## Guardrails

The [folder receipt tests](../../daemon/internal/library/desk_folder_actions_test.go) exercise nested directories, source preservation, duplicate retries, symlink rejection and safe retention of edited contents. The [toolbar widget test](../../app/test/desk_toolbar_undo_test.dart) exercises the single chronological undo entry and checks the reading area for persistent overlays.
