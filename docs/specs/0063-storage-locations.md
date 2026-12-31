# Storage locations

Artifact-Version: 1
Status: Implemented
Approved-By: maintainer, feature request of 2026-12-30; the detailed contract was written from that request and not reviewed line by line

## Intent

The library always lives in one folder of the home directory, and every recording is downloaded into it. A learner with a small system disk cannot put either somewhere else. Both folders become a choice on each device.

Non-goals: moving recordings that are already in the library, storing the library in a cloud folder or on an Android memory card, and a different library per account.

## Contract

### Recording folder

- The learner can choose where **new recordings** go on this device. Without a choice they go into the library as before. The setting never syncs.
- Coursive creates and uses a folder named `Coursive Recordings` inside the chosen one, with one folder per course. That folder must exist for a download to start. An unplugged drive therefore fails the download with a clear message and never fills the disk below its mount point.
- Slides, courseware, transcripts and notes stay in the library, because they sync and back up with it. Recordings outside the library do neither. The interface says so before the choice.
- A recording that is already in the library or in an earlier folder stays there and keeps playing. A later choice affects later downloads only.
- Each recording outside the library is recorded in this device's database with its path, size and time. No existing file is overwritten: a name in use gets a number. An interrupted download resumes in the same folder.
- Playback, transcription, video frames and canvas export with media use the recording wherever it is. While its drive is absent, playback uses the online stream.
- Removing a recording deletes the file only while its size and time still match. A changed file stays and is forgotten. If the drive is absent, removal fails and the record stays.
- `GET /api/locations/recordings` returns `folder`, `available`, `count` and `bytes`. `PUT` takes `folder`, or an empty string for the library. A folder inside the library, the private data folder or the sync folder is refused, as is one that is not writable. `GET /api/lectures/{id}/recording` serves the file with range requests to the app.
- Android offers the app's own folder on each storage volume, including a memory card. These need no permission, and Android removes them with the app. The interface says so. iPadOS keeps recordings in the library until access to an outside folder can be kept and tested.

### Library folder

- On computers the learner can move the library to another folder. Coursive uses a folder named `Coursive` inside the chosen one. It must be absent or empty, and separate from the current library, the private data folder, the sync folder and the recording folder. The backup of an old library version must be cleaned first, because it lies next to the library.
- Before anything changes, the target must pass a real test: create, sync, rename without replacing, a database in write-ahead mode, and enough free space.
- The app saves its open work first, as for other library switches. A client that cannot save cancels the move.
- On the same volume the folder is renamed. On another volume files are copied while the library stays usable. Coursive then pauses, copies what changed, compares the number and size of files, and switches. The old folder stays where it is. The interface shows it and never deletes it.
- The switch is one write of `config.json`. A failure before it, or a library that does not open after it, returns to the old folder. After a crash the next start opens the old folder if the switch was not written, and removes only a copy that Coursive marked as unfinished.
- If a chosen library folder is missing at start, Coursive shows its path and a retry. It does not create an empty library there. The learner can also return to the default folder, after a warning that the missing library stays where it is.
- The routes stay available while the library is closed, so they belong to the existing library switch group. `GET /api/upgrade/location` returns `folder`, `fixed`, `missing` and the kept `previous` folder. `POST /api/upgrade/location/check` returns the target, whether it is on the same volume, and the needed and free bytes. `POST /api/upgrade/location` starts the move and answers 202; progress uses the existing library events. `POST /api/upgrade/location/retry` opens a library that was missing, or the default folder with `default`. `DELETE /api/upgrade/location/previous` forgets the old folder's entry and deletes nothing.
- A library given on the command line cannot be moved. Android and iPadOS keep the library in the app's private storage, because its database needs file locking that shared storage and memory cards do not reliably offer.

### Access

Both settings belong to the learner. The assistant and external clients cannot change them, and `PUT /api/settings` refuses the recording folder.

## Plan

1. Recording folder: device table, download, playback, removal, both routes, settings and the Android volume list.
2. Library move: check, copy, switch, recovery and settings.

## Verification

- Download a recording into a chosen folder, play it with a range request, transcribe it and remove it. The library holds no copy.
- Change the folder, then play and remove the earlier recording.
- Remove the chosen folder, then download and delete: both fail with a message and nothing is created or forgotten.
- Put a file with the same name in the folder first: it is unchanged after the download and after removal.
- Edit a downloaded file, then remove the recording: the file stays.
- Move the library by rename and by copy with a note edited during the copy. Reopen it: the note, handwriting and local video links are intact.
- Stop the process at each step of a move. The next start opens a complete library each time.
- Refuse a move into the library itself, a non-empty folder and the sync folder.
- Start with a missing chosen folder: nothing is created, and a retry opens the library once it is back.

## Evidence

The recording folder is implemented. [Daemon tests](../../daemon/internal/library/recording_folder_test.go) cover downloads, resume, an absent drive, a changed folder and files that belong to the learner. [Route tests](../../daemon/internal/server/locations_test.go) cover refusals and range requests. [Settings tests](../../app/test/recording_folder_test.dart) cover computers and Android volumes. Writing to a real memory card has not been tested on a device.

The library move is implemented. [Daemon tests](../../daemon/internal/bootstrap/move_test.go) cover rename and copy, edits during the copy, a client that cannot save, a new folder that does not open, interrupted moves, a missing folder and refusals. [Settings tests](../../app/test/library_location_test.dart) cover the choice, progress and the missing folder. A daemon on Linux also moved a 700 MB library between two file systems, was killed during the copy and opened the original library. The same tests [run on Windows and macOS](../../.github/workflows/library-sync-platforms.yml), except for a real second drive.
