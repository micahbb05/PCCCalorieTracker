> **NEVER MERGE THIS BRANCH INTO `main`.** `ios-18-support` holds the iOS 18 version and stays separate, at Micah's request (2026-12-29). Do not merge, rebase or cherry-pick it into `main`, and do not open a pull request for it.

# Calorie Tracker

## Xcode builds: use the one shared build folder

Each separate build folder takes 2–3 GB, and one per session has filled this Mac's disk. All sessions and worktrees share one folder:

`~/Library/Developer/Xcode/DerivedData/CalorieTracker-shared`

Run every `xcodebuild` build or test through the lock, so sessions take turns:

```bash
lockf -k ~/Library/Developer/Xcode/CalorieTracker-shared.lock \
  xcodebuild build -scheme "Calorie Tracker" -destination "id=<simulator>" \
  -derivedDataPath ~/Library/Developer/Xcode/DerivedData/CalorieTracker-shared
```

- Always pass that `-derivedDataPath`. Do not create build folders in a scratchpad, `/tmp` or a worktree, and do not leave the flag out: Xcode then makes a new folder for each worktree.
- If a build tool other than `xcodebuild` is used, such as XcodeBuildMCP, point its derived data path at the same folder. If it can't use the lock, use `xcodebuild` as above.
- If the command waits, another session is building. Let it wait (run it in the background if it may take long). Do not delete the lock file, stop the other build or switch to another folder.
- The next build from another worktree replaces the built app. To install, launch or keep an app, copy it to your scratchpad inside the same locked command as the build (`lockf -k <lock> sh -c 'xcodebuild … && cp -R … …'`), then use the copy. Delete the copy when done.
- Put `-resultBundlePath` output in your scratchpad, and delete it when you no longer need it.
- Do not delete the shared folder while another session may be using it.
