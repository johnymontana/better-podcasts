# Verify local audio

[3B · #14](https://github.com/johnymontana/better-podcasts/issues/14) protects
[L2 · Prepare and play offline](../DesignSpike/UserStories.md#l2-prepare-and-play-offline).
Compare the [Postcard Offline screen](../DesignSpike/Previews/offline.png) and
[Discover](../DesignSpike/Previews/home.png) with Offline → On this device
and Discover → show → episode in the current player. The badge and the playable
list must agree. Trip preparation and its total belong to
[#16](https://github.com/johnymontana/better-podcasts/issues/16).

## Simulator

Run the production scheme with the bundled audio and temporary Relate stores.

~~~sh
xcodebuild -project BetterPodcasts.xcodeproj -scheme BetterPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17e' \
  -parallel-testing-enabled NO test \
  -only-testing:BetterPodcastsTests/DownloadManifestTests \
  -only-testing:BetterPodcastsUITests/NavigationTests/testSaveDownloadPlayAndRelaunch
~~~

Require both selectors to execute and pass. The UI test saves, downloads and
plays Morning ferry. After relaunch it checks the paused position, playlist,
Saved badge and a single available file in Offline. The unit tests exercise
real file moves and Relate commits. They supply local HTTP responses, suspended
tasks and callback errors. No publisher request is required.

[ADR-0006](adr/0006-media-manifest.md) defines the upgrade and recovery rules.
The crash tests stop before the rename or after the rename but before the
ready transaction. Reopening twice must yield a single playable file, the
same history and the same elapsed time. The replacement test changes PCM
samples under the same episode identity and checks the new SHA-256 revision.

## Physical release check

Assign this run to [#18](https://github.com/johnymontana/better-podcasts/issues/18).
Repeat on a phone and tablet using a disposable library with models off. Record
the build, OS, hardware, connection, available storage and observed counts.
Keep titles, media URLs, library files and listening history out of diagnostics.

1. Upgrade a build with a manual download, playback progress and the episode
   in two lists. In Airplane Mode confirm one badge, one entry, the saved
   position and local playback. Remove one preparation pin when the trip UI
   is available. The remaining pins must keep the file.
2. On Wi-Fi start a long download. Background the app and lock the screen.
   Check progress after unlocking. Allow a second download to finish while
   suspended. Verify one background completion after the ready commit and
   one file on relaunch. Count callbacks with debugger breakpoints. Repeat
   without a debugger so iOS can suspend the process normally.
3. Interrupt connectivity, cancel during a transfer and retry. Confirm late
   events cannot undo cancellation or replace newer audio. Check free-space
   handling on a low-storage test device. Retry after making space.
4. Restore the library without its excluded audio. Check that the badge clears,
   the queue and position remain, and tapping Download recovers the file
   online. For a protected file, unlock and retry before assuming it is gone.
5. Repeat with larger text, VoiceOver, dark appearance and Reduce Motion. Check
   the spoken download, progress, cancel and remove actions. On both devices
   verify that the available count matches the files that actually play.
