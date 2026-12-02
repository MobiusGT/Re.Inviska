# Re:Inviska Security & Performance Audit

**Scope:** Read-only audit of the 8 target files (`MKVToolNixInstallerService.swift`, `GzipDecompressor.swift`, `FilenameFormatter.swift`, `MKVExtractRunner.swift`, `ProcessRunner.swift`, `AppViewModel.swift`, `FilesListView.swift`, `scripts/package-dmg.sh`), with targeted read-only confirmation in `MKVMergeInspector.swift`, `CodecExtensionMapper.swift`, and `ReInviskaApp.swift` where required to verify specific findings.

---

## Critical

### 1. Unverified DMG Mounting, Blind Quarantine Removal, and Arbitrary Binary Execution

- **Location:** `Sources/ReInviskaCore/Services/MKVToolNixInstallerService.swift:223-259`, `300-310`, `338-394`
- **Concrete Failure / Exploit Scenario:**
  `installOrUpdateOfficial` downloads a `.dmg` from the internet and immediately mounts it with `/usr/bin/hdiutil attach <dmg> -nobrowse -readonly -noverify -plist` (`303`), skipping both `hdiutil`'s own image checksum verification (`-noverify`) and any cryptographic hash check (SHA-256/SHA-512 against official release checksums). It then copies `MKVToolNix*.app` directly over the live `managedAppURL` (`246`), unconditionally strips Gatekeeper quarantine with `/usr/bin/xattr -dr com.apple.quarantine` (`247`, `371-376`) **without ever running `codesign --verify` or checking signing identity / notarization**, and immediately executes `Contents/MacOS/mkvmerge --version` and `mkvextract --version` (`250`, `378-394`). Because Re:Inviska is unsandboxed, any compromised mirror/CDN, hijacked download link (see Finding #2), or tampered DMG achieves immediate arbitrary code execution bypassing Gatekeeper. Furthermore, because `installAppAtomically` replaces `managedAppURL` *before* `verifyInstalledBinaries`, a corrupt or wrong-architecture bundle permanently clobbers the user's previously working managed installation with no rollback.
- **Minimal Targeted Fix:**
  1. Fetch and parse the official release checksum file from `https://mkvtoolnix.download/macos/releases/<version>/` (e.g., `sha512sums.txt` / `sha256sums.txt`) and verify the downloaded DMG digest using `CryptoKit` (`SHA256`/`SHA512`) before calling `hdiutil attach`.
  2. Remove `-noverify` from `hdiutil attach` (`303`).
  3. Perform verification **on `stagingURL` prior to the atomic swap**: run `/usr/bin/codesign --verify --deep --strict --verbose=2 <stagingURL>` and validate the bundle's signing authority / Apple Developer Team ID (`codesign -dv --verbose=4` or `SecStaticCodeCheckValidity` with a designated requirement matching Moritz Bunkus's Developer ID) before stripping quarantine or executing `--version`. Only remove `com.apple.quarantine` (or avoid stripping quarantine if Gatekeeper already accepts a notarized Developer ID bundle) and swap `stagingURL` into `managedAppURL` after all checks pass.
- **Regression Risk:** Low–Medium. Pinning a Developer ID Team ID will fail if MKVToolNix upstream changes its signing certificate or ships an ad-hoc/unsigned test build; handle mismatch with a clear, actionable `verificationFailed` error message and keep the Homebrew fallback intact. Removing `-noverify` adds ~1–2 seconds during DMG mount.

---

### 2. Missing HTTPS Host Validation, Version Path Traversal, and Unrestricted Redirects in Installer

- **Location:** `Sources/ReInviskaCore/Services/MKVToolNixInstallerService.swift:60-80`, `85-136`, `160-220`, `489-573`
- **Concrete Failure / Exploit Scenario:**
  1. **Arbitrary download origin via HTML `href`:** `parseDMGDownloadURL` (`96-135`) matches only `lastPathComponent` against `MKVToolNix-<version>...dmg` and returns `URL(string: bestArm64.href, relativeTo: baseDirectoryURL)?.absoluteURL` without checking `scheme == "https"`, `host == "mkvtoolnix.download"`, or path prefix `/macos/releases/`. A malicious or injected link such as `https://attacker.example/MKVToolNix-90.0-1-arm64.dmg`, `//attacker.example/...`, or `file:///tmp/MKVToolNix-90.0-1-arm64.dmg` is accepted. Notably, `StreamingDMGDownloader.urlSession(_:downloadTask:didFinishDownloadingTo:)` (`539`) uses `if let http = downloadTask.response as? HTTPURLResponse`, so a `file://` URL bypasses the HTTP 2xx check completely.
  2. **Version path traversal:** `parseLatestVersion` (`60-80`) accepts arbitrary text from `<version>` without format validation. `resolveDMGDownloadURL` (`184`) appends `"\(variant)/"` directly to `macOSReleasesRootURL`; a crafted `<version>` containing `../` traverses outside `/macos/releases/`.
  3. **Unrestricted HTTP 3xx redirects:** Neither `urlSession.data(for:)` (`167`, `191`) nor `StreamingDMGDownloader` (`489-573`) implements `urlSession(_:task:willPerformHTTPRedirection:newRequest:completionHandler:)`, so a 302 response can redirect downloads to an arbitrary third-party host.
- **Minimal Targeted Fix:**
  1. Validate `resolvedVersion` in `parseLatestVersion` against `^\d+(?:\.\d+){1,3}$` before returning.
  2. In `parseDMGDownloadURL` (and re-assert in `downloadDMG`), reject any resolved `URL` unless `url.scheme?.lowercased() == "https"`, `url.host?.lowercased() == "mkvtoolnix.download"`, `url.standardized.path.hasPrefix("/macos/releases/")`, and `url.port == nil`.
  3. Require `guard let http = downloadTask.response as? HTTPURLResponse, (200...299).contains(http.statusCode)` in `StreamingDMGDownloader` (`539`).
  4. Implement `urlSession(_:task:willPerformHTTPRedirection:newRequest:completionHandler:)` on a shared pinning/redirect delegate used by both metadata fetches and `StreamingDMGDownloader`, allowing redirects only to `https` URLs on `mkvtoolnix.download` (and any explicitly allowlisted official mirror host, if upstream ever uses one).
- **Regression Risk:** Low. If `mkvtoolnix.download` ever redirects macOS DMG downloads to a dedicated CDN subdomain (e.g., `*.mkvtoolnix.download` or `fosshub`), strict exact-host redirect checks would fail with a download error until the CDN host is added to the allowlist.

---

## High

### 3. Path Traversal Bypass in `FilenameFormatter.sanitize` via Unicode Combining Marks & Missing Containment Check

- **Location:** `Sources/ReInviskaCore/Services/FilenameFormatter.swift:5-14`, `47-70`, `92-109`; `Sources/ReInviskaCore/Services/MKVExtractRunner.swift:67-175`; `Sources/ReInviskaCore/ViewModels/AppViewModel.swift:738`, `926`
- **Concrete Failure / Exploit Scenario:**
  1. **Grapheme-cluster `/` and `:` sanitization bypass:** `FilenameFormatter.sanitize(_:)` (`9-12`) calls `.replacingOccurrences(of: "/", with: "_")` and `.replacingOccurrences(of: ":", with: "_")` **without `options: .literal`** (and not at the Unicode scalar level). Foundation's default `replacingOccurrences` operates on Extended Grapheme Clusters rather than individual scalars. When an untrusted MKV attachment filename (or track name / language tag) contains `/` (`U+002F`) immediately followed by a combining mark such as Combining Grapheme Joiner (`U+034F`), Combining Acute Accent (`U+0301`), or Variation Selector-16 (`U+FE0F`), `replacingOccurrences` does not match `"/"` and leaves the literal ASCII `/` byte (`0x2F`) intact. Verified on macOS Swift 6: `sanitize("../\u{034F}payload")` returns `"../\u{034F}payload"`, bypasses the `sanitized == ".."` check (`94`), and `targetDir.appendingPathComponent("../\u{034F}payload", isDirectory: false)` (`108`) resolves via POSIX `..` into the **parent directory outside `outputDirectory` (or escapes `Fonts/` into `outputDirectory`)**. The same bypass injects `/` into `trackFilename` via `track.trackName` or `language`.
  2. **No post-resolution containment check & dotfile overwrites:** Neither `attachmentOutputURL` nor `MKVExtractRunner.resolvePlan` verifies that the resolved output path stays strictly within `targetDir`. Additionally, `attachmentFilename(for:)` (`92-98`) permits hidden dotfiles (e.g., `.zshenv`, `.zshrc`, `.bash_profile`), while `ExtractionPreferences` defaults to `existingFileBehavior = .overwrite` (`AppViewModel.swift:926`) and `outputDirectory = file.sourceDirectory` (`AppViewModel.swift:738`). Extracting an untrusted MKV placed in `~` or a project directory with `extractAttachmentsToFontsFolder == false` can silently create or overwrite dotfiles and sibling files.
- **Minimal Targeted Fix:**
  1. Rewrite `sanitize(_:)` to filter/map at the **Unicode scalar** level: strip all `CharacterSet.controlCharacters` (including `\0`), replace any scalar equal to `"/"` (`0x2F`), `":"` (`0x3A`), or `"\\"` with `"_"`, and pass `options: .literal` if any string-level replacement remains.
  2. In `attachmentFilename(for:)`, strip or replace leading `.` characters (e.g., prefix `"_"` or fallback to `"attachment_\(attachment.id)"` when empty, `.`, `..`, or starting with `.`).
  3. Add a containment assertion in `FilenameFormatter.attachmentOutputURL` and `MKVExtractRunner.resolvePlan` verifying `targetURL.standardizedFileURL.deletingLastPathComponent() == expectedDir.standardizedFileURL` (and rejecting `targetURL.lastPathComponent` containing `"/"`, `".."`, or `""`), falling back to a safe generated name on violation.
- **Regression Risk:** Very low. Legitimate filenames containing Unicode text (CJK, accented characters, emoji) remain untouched because only the ASCII `/` (`0x2F`), `:` (`0x3A`), control scalars, and leading dots on attachments are rewritten.

---

### 4. Symlink Traversal & Non-Atomic Swap Hazards in DMG App Staging and Quarantine Removal

- **Location:** `Sources/ReInviskaCore/Services/MKVToolNixInstallerService.swift:245-254`, `322-376`
- **Concrete Failure / Exploit Scenario:**
  1. **Symlink escape from DMG bundle:** `findMKVToolNixApp` (`322-335`) does not check `URLResourceKey.isSymbolicLinkKey` or `isDirectoryKey`. `installAppAtomically` (`350`) calls `FileManager.copyItem(at: sourceAppURL, to: stagingURL)`, which preserves symlinks inside the untrusted DMG bundle, and lines `355` (`isExecutableFile(atPath:)`) follow symlinks. If `MKVToolNix.app` itself or `Contents/MacOS/mkvmerge` (or any nested entry) is a symlink pointing outside the bundle, the check passes against the external target.
  2. **Arbitrary quarantine stripping via symlink traversal:** `stripQuarantineAttribute` (`371-376`) runs `/usr/bin/xattr -dr com.apple.quarantine <appURL.path>` **without `-s`** (and without `--`). On macOS, `xattr -dr` follows symlinks when `-s` is omitted; a symlink inside a crafted DMG bundle pointing to another quarantined file or `.app` on the user's machine causes `xattr` to strip `com.apple.quarantine` from that arbitrary target.
  3. **Broken-symlink TOCTOU & non-atomic verification order:** Line `359` branches on `fm.fileExists(atPath: destinationAppURL.path)`, which returns `false` if `destinationAppURL` is a dangling symlink, causing `moveItem` (`367`) to fail. Combined with running `verifyInstalledBinaries` after `installAppAtomically` (`246-250`), a failed install leaves a broken bundle at `managedAppURL`.
- **Minimal Targeted Fix:**
  1. In `findMKVToolNixApp`, inspect `resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])` and require `isDirectory == true && isSymbolicLink == false`.
  2. After copying to `stagingURL`, enumerate all entries in `stagingURL` (with `FileManager.enumerator` and `.isSymbolicLinkKey`) and verify that every symlink's resolved target (`resolvingSymlinksInPath().standardizedFileURL.path`) stays within `stagingURL.resolvingSymlinksInPath().standardizedFileURL.path + "/"` (rejecting any escaping symlink, and verifying `stagedMerge` and `stagedExtract` are regular executables inside `stagingURL`).
  3. Pass `["-drs", "com.apple.quarantine", "--", stagingURL.path]` to `xattr` (only after `codesign --verify` succeeds on `stagingURL`), verify binaries in `stagingURL`, and only then swap into `destinationAppURL` using `lstat` / `attributesOfItem` (which detects broken symlinks) to remove a dangling symlink or call `replaceItemAt`.
- **Regression Risk:** Low. Official `MKVToolNix.app` bundles contain internal relative framework symlinks (e.g., `Versions/Current`), which all resolve *inside* the `.app` bundle and therefore pass the bundle-containment check.

---

### 5. Unbounded Gzip Decompression (Decompression Bomb DoS) & Malformed-Stream Spin Loop

- **Location:** `Sources/ReInviskaCore/Services/GzipDecompressor.swift:28-33`, `35-139`; callers `Sources/ReInviskaCore/Services/MKVToolNixInstallerService.swift:160-177`, `179-220`
- **Concrete Failure / Exploit Scenario:**
  1. **Decompression bomb / OOM crash:** `GzipDecompressor.decompress(_:)` (`104-136`) appends 64 KB chunks to `output` with **no maximum decompressed byte cap**, and `fetchLatestOfficialVersion()` (`167`) buffers the entire HTTP response via `urlSession.data(for:)` with no response-size limit. Because gzip achieves ~1000:1 compression on repetitive data, a ~1 MB malicious response served for `latest-release.xml.gz` (normally < 10 KB) expands to >1 GB in RAM, exhausting memory and crashing Re:Inviska (also triggered automatically on startup via `performStartupChecks()`).
  2. **Infinite CPU spin on malformed stream:** Lines `127-134` unconditionally `continue` on `COMPRESSION_STATUS_OK`. If a truncated or crafted deflate stream causes `compression_stream_process` (with `COMPRESSION_STREAM_FINALIZE`) to return `COMPRESSION_STATUS_OK` while `produced == 0 && stream.src_size == 0`, the `while true` loop spins indefinitely at 100% CPU.
  3. **Unchecked RFC 1952 trailer:** Lines `82-87` slice off the final 8 bytes (CRC32 + ISIZE) without verifying them against the decompressed payload.
- **Minimal Targeted Fix:**
  1. Add a `maxOutputBytes: Int = 4 * 1024 * 1024` parameter (e.g., 1–4 MB, orders of magnitude above `latest-release.xml`) to `decompress(_:maxOutputBytes:)` and `decompressIfNeeded(_:maxOutputBytes:)`; check `output.count + produced <= maxOutputBytes` *before* appending and throw a new `GzipError.outputLimitExceeded`.
  2. In the decode loop (`128-129`), guard against zero progress: if `status == COMPRESSION_STATUS_OK && produced == 0 && stream.src_size == 0`, throw `GzipError.decompressionFailed`.
  3. Verify the 4-byte little-endian `ISIZE` (`UInt32(truncatingIfNeeded: output.count)`) and `CRC32` (using `zlib`'s `crc32` already available in `/usr/lib/libz` via `Darwin`/Foundation, or pure Swift CRC32 table) against the 8-byte trailer.
  4. Reject oversized HTTP responses in `fetchLatestOfficialVersion` / `resolveDMGDownloadURL` (e.g., check `expectedContentLength` and stream-cap at 2 MB).
- **Regression Risk:** Very low. Real `latest-release.xml.gz` files are only a few kilobytes; a 4 MB decompressed cap leaves >100× headroom and will not affect valid releases.

---

### 6. Orphaned Child Processes & Mounted DMGs on App Quit, Plus Cancellation Hangs and Grandchild Pipe Deadlocks

- **Location:** `Sources/ReInviskaCore/Services/ProcessRunner.swift:41-126`, `151-255`; `Sources/ReInviskaCore/ViewModels/AppViewModel.swift:118-119`, `244`, `358`, `370`, `525`, `770-863` (confirmed in `Sources/ReInviska/ReInviskaApp.swift:6-49`)
- **Concrete Failure / Exploit Scenario:**
  1. **Orphaned processes and mounted DMGs on `⌘Q`:** `ReInviskaAppDelegate` (`ReInviskaApp.swift:6-49`) does not implement `applicationWillTerminate` or `applicationShouldTerminate`, `AppViewModel` has no shutdown cleanup, `ProcessRunner` tracks no active child PIDs, and `addURLs` / `reprobeCuesheetsForLoadedFiles` (`AppViewModel.swift:244, 358, 370, 525`) spawn untracked fire-and-forget `Task`s. Quitting during batch extraction, large folder inspection, official DMG installation, or Homebrew installation leaves `mkvextract`, `mkvmerge`, `hdiutil`, or `brew` running as orphans—continuing to write partial files to disk, holding Homebrew locks, and leaving `/Volumes/MKVToolNix-...` mounted and temp `.dmg`/staging files leaked.
  2. **Grandchild pipe-FD deadlock:** `ProcessRunner.runAndCapture` (`45`) and `runStreaming` (`161`) do not resume their continuation until `s.processTerminated && s.stdoutClosed && s.stderrClosed`. If a child (especially `/opt/homebrew/bin/brew` spawning `curl`/`ruby`/`git` helpers or `hdiutil` spawning disk-image helpers) forks a grandchild that inherits stdout/stderr write FDs and outlives the parent or survives `SIGTERM`, pipe EOF never arrives and the `await` **hangs permanently**.
  3. **Ineffective cancellation & PID race:** `onCancel` (`117-126`, `246-255`) sends `SIGTERM` only once to `pid` (not to a process group) with **no `SIGKILL` escalation** if the process ignores `SIGTERM` or stalls on SMB/NAS I/O, locking `batchRunState = .running` and preventing the progress sheet from closing. Moreover, if the calling `Task` is already cancelled before `process.run()` (`92-101`, `221-230`), `ProcessRunner` still spawns the executable before killing it, and lines `99`/`228` call `Darwin.kill(pid, SIGTERM)` without re-checking `!s.processTerminated` (racing with `terminationHandler` on an exited/potentially reused PID). Finally, `process.standardInput` is never redirected to `FileHandle.nullDevice`, risking interactive stdin stalls.
- **Minimal Targeted Fix:**
  1. Maintain a thread-safe (`OSAllocatedUnfairLock`) registry of active child `pid_t`s in `ProcessRunner` with a `terminateAllActiveProcesses()` method (sending `SIGTERM`, waiting briefly, then `SIGKILL`), and invoke it (along with cancelling `activeExtractionTask`, `activeInstallTask`, and tracked inspection tasks) from `applicationWillTerminate(_:)` in `ReInviskaAppDelegate`.
  2. In `ProcessRunner`, set `process.standardInput = FileHandle.nullDevice`; abort *before* `process.run()` if `state.withLock { $0.cancelled }` or `Task.isCancelled` is already true; re-check `!s.processTerminated` before `Darwin.kill` on lines `99`/`228`.
  3. On `onCancel`, escalate `SIGTERM` → `SIGKILL` after a short grace period (e.g., 2–3 seconds) if `!s.processTerminated`.
  4. Once `s.processTerminated` is true, start a short drain timeout (e.g., 1–2 seconds) after which `stdoutPipe`/`stderrPipe` `readabilityHandler`s are cleared and closed and `finishIfReady` resumes even if a lingering grandchild kept a write FD open.
- **Regression Risk:** Low. A 1–2s post-termination EOF drain timeout still captures all normal buffered output from `mkvmerge`/`mkvextract` (whose pipes flush immediately on exit) while guaranteeing no permanent hang from grandchild FD inheritance.

---

### 7. Main-Thread Synchronous File I/O on Large Folder Drops & Redundant Main-Thread `resolvePlan` During Batch Extraction

- **Location:** `Sources/ReInviskaCore/ViewModels/AppViewModel.swift:406-412`, `456-461`, `468-508`, `786`; `Sources/ReInviskaCore/Services/MKVExtractRunner.swift:32-187`, `269`
- **Concrete Failure / Exploit Scenario:**
  1. **UI freeze on folder drop:** `AppViewModel` is `@MainActor`. `addURLs(_:)` (`407`) invokes `Self.collectSupportedFiles(from: inputURLs)` **synchronously on the main thread**, walking entire dropped directory hierarchies with `FileManager.enumerator` (`489-499`) and calling `url.resolvingSymlinksInPath()` (`realpath` syscalls) on every matching file—then calling `canonicalPath(for:)` again for every existing and newly discovered file on lines `410-411` and `457-458`. Dropping a folder with 200+ MKVs or thousands of non-MKV siblings (especially on an external drive or SMB/NAS share) freezes the entire UI (beachball / App Hang) until traversal finishes.
  2. **Double `stat()` I/O & TOCTOU during extraction:** Inside `beginExtraction()`'s `@MainActor` `Task`, line `786` calls `MKVExtractRunner.resolvePlan(plan)` synchronously on `@MainActor`, issuing `FileManager.fileExists(atPath:)` `stat()` syscalls for every track, timecode, cue, chapter, tag, cuesheet, and attachment (thousands of syscalls across a 200-file anime batch with `.skip` or `.autoRename`). Immediately afterward, `model.extractor.extract(plan:...)` (`798` → `MKVExtractRunner.swift:269`) calls `Self.resolvePlan(plan)` a **second time**, doubling filesystem metadata I/O and creating a TOCTOU mismatch where the logged command preview (`788-792`) can differ from the filenames actually passed to `mkvextract`.
- **Minimal Targeted Fix:**
  1. Move `Self.collectSupportedFiles(from: inputURLs)` (and canonical-path deduplication against a snapshot of existing canonical paths) off `@MainActor` via `await Task.detached(priority: .userInitiated) { ... }.value`, showing `isInspectingFiles = true` while scanning. Cache each `MKVFile`'s canonical path once instead of calling `resolvingSymlinksInPath()` repeatedly.
  2. Resolve each `ExtractionPlan` **once** off `@MainActor` (e.g., pass the pre-resolved `ResolvedExtractionCommand` into `MKVExtractRunner.extract(plan:resolved:mkvextractURL:onMessage:)`, or have `extract` emit the command preview via callback right after resolving once), eliminating both the main-thread `stat()` calls and the TOCTOU double-resolve.
- **Regression Risk:** Very low. Behavior and log output remain identical; directory scans become interruptible and responsive without changing any UI flow.

---

### 8. Severe SwiftUI `FilesListView` Redraw Overhead & O(N × M) `files.didSet` Mutation Storm on 200+ MKVs

- **Location:** `Sources/ReInviskaCore/ViewModels/AppViewModel.swift:26-32`, `188-224`, `587-601`, `634-640`, `650-724`; `Sources/ReInviskaCore/Views/FilesListView.swift:47-60`, `132-235`, `355-431`
- **Concrete Failure / Exploit Scenario:**
  1. **O(N × M) `files.didSet` storm:** `files: [MKVFile]` has a `didSet` observer (`26-32`) that allocates `Set(files.map(\.id))`, mutates `selectedFileIDs`, and calls `syncMenuState()` (which scans `files` via `hasAnyCheckedItem`). Because `MKVFile` is a value type, mutating nested properties inside loops fires `files.didSet` and `@Observable` notifications **on every single iteration**:
     - With 200 MKVs × 50 font attachments (10,000 attachments), clicking Batch Extract → **Attachments** (`toggleBatchItem(.attachments)`, `717-722`) triggers `files.didSet` **10,000 times** on `@MainActor`, hashing 2,000,000 UUIDs, firing `selectedFileIDs` observation 10,000 times, and running `syncMenuState()` 10,000 times in a single click (multi-second UI freeze).
     - `expandAll()` / `collapseAll()` (`587-601`) fire `files.didSet` 400 times for 200 files; `toggleAllAttachments(fileID:)` (`634-640`) fires it once per attachment; `toggleBatchItem(.track(...))` (`700-704`) fires it once per file.
  2. **Defeated virtualization & full-tree redraws in `FilesListView`:**
     - `FilesListView` nests an eager `VStack` + `ForEach(file.tracks)` + `ForEach(file.attachments)` (`133-160`, `392-429`) inside `LazyVStack` inside a 2-axis `ScrollView([.vertical, .horizontal])` (`47-59`), with `.fixedSize(horizontal: true, vertical: false)` on every track, chapter, and attachment row (`253`, `289`, `408`). When expanded (the default `autoExpandFiles = true`), SwiftUI eagerly instantiates and measures all tracks and all 50–100+ attachments per section instead of virtualizing individual rows.
     - All rows are helper methods on a monolithic `FilesListView` reading `@Bindable model` (`model.files`, `model.selectedFileIDs`, `model.preferences`). Toggling one checkbox or clicking one file header invalidates the entire `FilesListView.body`, rebuilding thousands of SwiftUI row nodes and inline `Binding` closures.
     - Line `411` calls `ByteCountFormatter.string(fromByteCount: size, countStyle: .file)` inline inside the `ForEach(file.attachments)` render pass for every attachment on every redraw.
  3. **Repeated full scans in `batchExtractItems`:** Every `model.files` mutation (including expand/collapse!) recomputes `batchExtractItems` (`188-224`), which calls `selectionState(for:)` (`650-693`) in nested loops over all track types, indices, files, tracks, and all attachments.
- **Minimal Targeted Fix:**
  1. **Batch mutations in `AppViewModel`:** In `expandAll()`, `collapseAll()`, `toggleAllAttachments(fileID:)`, and `toggleBatchItem(_:)`, mutate a local `var updated = files` copy and assign `files = updated` **once** at the end. Move `selectedFileIDs.formIntersection(validIDs)` out of `files.didSet` into `removeFile`, `removeSelectedFiles`, and `clearList` (the only operations that remove IDs).
  2. **Flatten visible rows for true `LazyVStack` virtualization & extract `Equatable` row subviews:** Compute a flat `[FilesListRow]` (enum with stable IDs: `.fileHeader`, `.track`, `.chapters`, `.cuesheet`, `.tags`, `.attachmentsHeader`, `.attachment`) only for currently expanded sections, feed that flat list to `LazyVStack`, and extract lightweight `Equatable` leaf row structs taking primitive values + lightweight action closures (passing `isSelected: Bool` to `FileHeaderRow` rather than reading `model.selectedFileIDs` inside the monolithic body).
  3. Pre-format or cache attachment size strings (or share a single static formatter / compute once on `MKVAttachment` decode) instead of invoking `ByteCountFormatter.string(fromByteCount:countStyle:)` inside `body`.
  4. Compute `batchExtractItems` in a **single pass** over `files` (accumulating `(total, selected)` counts in dictionaries) rather than nested `O(T_max × F × T)` loops, and cache it so pure expand/collapse toggles don't rescan all tracks and attachments.
- **Regression Risk:** Low. Preserves 100% of Inviska v11 visual hierarchy, indentation, disclosure chevrons, tri-state checkboxes, selection highlight, horizontal/vertical scrolling, and context menus. Care is needed only to keep `ForEach` row IDs stable (e.g., `(file.id, rowKind)`) so SwiftUI focus/accessibility and checkbox animations stay smooth.

---

## Medium

### 9. Unbounded Memory Growth from Eager `rawJSON`, Extraction `Diagnostics`, Pipe Buffers, and MainActor Task Flooding

- **Location:** `Sources/ReInviskaCore/Views/FilesListView.swift:231-233` (confirmed in `Sources/ReInviskaCore/Services/MKVMergeInspector.swift:105-117`, `232-239`); `Sources/ReInviskaCore/Services/MKVExtractRunner.swift:293-323`; `Sources/ReInviskaCore/Services/ProcessRunner.swift:68`, `79`, `190`, `205`; `Sources/ReInviskaCore/ViewModels/AppViewModel.swift:788-812`, `827`, `886-891`
- **Concrete Failure / Exploit Scenario:**
  1. **Eager pretty-printed `rawJSON` retained per file:** `MKVMergeInspector.decodeJSON` (`105`, `114`, `232-239`) parses every file's `mkvmerge -J` stdout a second time via `JSONSerialization`, pretty-prints it with `.sortedKeys`, and retains the full `rawJSON: String` in `MKVFile` indefinitely—even though it is only ever read when the user explicitly clicks *"Show mkvmerge JSON"* (`FilesListView.swift:231`). Across 200–1,000 anime MKVs (50–300 KB pretty JSON each), this retains tens to hundreds of megabytes of dead text in memory and adds unnecessary JSON re-serialization CPU/memory spikes across 4 concurrent inspections.
  2. **Unbounded `Diagnostics` & byte-uncapped log entries:** `MKVExtractRunner.extract` (`293-323`) appends every `#GUI#warning` and `#GUI#error` to unbounded `[String]` arrays. A damaged or crafted MKV generating tens of thousands of warnings/errors grows `Diagnostics` without limit and then concatenates all errors into a single multi-MB string (`errors.joined(separator: "; ")`, `AppViewModel.swift:827`), bypassing `AppViewModel.logs`'s 2,000-entry count cap (`888-890`). Similarly, `displayCommandString` (`788`) logs every expanded attachment path verbatim (tens of KB per file), and `logs.removeFirst(logs.count - 2000)` (`889`) performs an O(2000) array shift on every append once full.
  3. **Uncapped `ProcessRunner` buffers:** `runAndCapture` (`68`, `79`) has no byte cap on `stdout`/`stderr`, and `runStreaming` (`190`, `205`) has no max line-buffer length cap if a process outputs gigabytes without `\n`/`\r`.
  4. **MainActor Task flood & out-of-order progress race:** `AppViewModel.swift:798-812` spawns an unstructured `Task { @MainActor in ... }` for *every single output line* from `mkvextract`. On corrupt/noisy MKVs emitting thousands of lines/second, this floods the MainActor queue and can deliver stale `.progress` updates out of order across file boundaries (overwriting `currentFileProgress = 0` after the loop advances to the next file).
- **Minimal Targeted Fix:**
  1. Stop storing `rawJSON` eagerly in `MKVFile` during batch load (or keep it optional/nil) and fetch `mkvmerge -J` on demand when the user clicks *"Show mkvmerge JSON"*.
  2. Cap `Diagnostics.warnings` and `Diagnostics.errors` (e.g., retain first 100 entries plus a total counter), truncate individual log lines in `appendLog` (e.g., 4 KB cap), and trim `logs` in chunks (e.g., when `logs.count > 2500`, remove down to 2000) or use a ring buffer.
  3. Add configurable `maxCaptureBytes` (e.g., 32 MB for `mkvmerge -J`) in `ProcessRunner.runAndCapture` and a per-line cap (e.g., 64 KB) in `runStreaming`.
  4. Tag progress callbacks with the file index (or batch/coalesce messages on an `AsyncStream` / periodic 50ms flush) so MainActor updates stay bounded and stale progress ticks from a finished file are ignored.
- **Regression Risk:** Low. Fetching `mkvmerge -J` on demand adds ~50–150 ms only when opening the JSON inspector sheet (and fails gracefully if the file was moved/deleted since loading).

---

### 10. Leading-Dash (`-`) and `@`-Prefix Argument / Option-File Injection via Unvalidated Non-File URLs

- **Location:** `Sources/ReInviskaCore/Views/FilesListView.swift:463-478`; `Sources/ReInviskaCore/ViewModels/AppViewModel.swift:468-503`; `Sources/ReInviskaCore/Services/MKVExtractRunner.swift:40`, `78`, `94`, `110`, `131`, `141`, `151`, `165` (confirmed in `Sources/ReInviskaCore/Services/MKVMergeInspector.swift:129`, `221`)
- **Concrete Failure / Exploit Scenario:**
  `FilesListView.loadFileURL` (`471-472`) accepts string drag items via `URL(string: str)` without checking `url.isFileURL`. `AppViewModel.collectSupportedFiles` (`483-503`) calls `url.standardizedFileURL` without validating `url.isFileURL`; for a relative non-file URL (e.g., `URL(string: "--redirect-output=/tmp/out.mkv")` or `URL(string: "@options.mkv")`), `standardizedFileURL` is a no-op and `.path` remains relative, starting with `-` or `@`. Neither `MKVMergeInspector` (`arguments: ["-J", fileURL.path]` / `[fileURL.path, "cuesheet", tempURL.path]`) nor `MKVExtractRunner.resolvePlan` (`[plan.sourceURL.path, "--gui-mode", ...]`, plus bare `resolved.path` for `chapters`, `tags`, `cuesheet`) enforces `isFileURL` or an absolute path starting with `/` (nor checks that `track.id` and `attachment.id` are non-negative, preventing `-1:...` specs). In MKVToolNix, arguments starting with `-` are parsed as CLI flags and arguments starting with `@` are expanded as **MKVToolNix option files**, injecting arbitrary options into `mkvmerge`/`mkvextract`. *(Standard Finder `file://` URLs with leading-dash basenames such as `/Users/name/-movie.mkv` already begin with `/` and are not affected.)*
- **Minimal Targeted Fix:**
  1. In `FilesListView.loadFileURL` (`466-474`) and `AppViewModel.collectSupportedFiles` (`484`), require `url.isFileURL` (or convert file paths via `URL(fileURLWithPath:)`) and reject non-file URLs.
  2. In `MKVMergeInspector` and `MKVExtractRunner.resolvePlan`, normalize source and output paths via `URL(fileURLWithPath: url.path).standardizedFileURL.path` (guaranteeing a leading `/` so neither `-` nor `@` can appear at position 0), and guard `track.id >= 0` / `attachment.id >= 0` before building `"\(id):\(path)"`.
- **Regression Risk:** None. Every valid local file on macOS has an absolute `file://` path beginning with `/`.

---

### 11. Cancellation Race & Permanent Continuation Leak in `StreamingDMGDownloader`

- **Location:** `Sources/ReInviskaCore/Services/MKVToolNixInstallerService.swift:489-573`
- **Concrete Failure / Exploit Scenario:**
  In `StreamingDMGDownloader.download(from:)` (`509-520`), `withTaskCancellationHandler`'s `onCancel` calls `task.cancel(); session.invalidateAndCancel()` concurrently with the body entering `withCheckedThrowingContinuation`. If cancellation occurs before `state.withLock { $0.continuation = continuation }` (`513`) executes, `urlSession(_:task:didCompleteWithError:)` can invoke `finish(with:)` (`563-572`) first—setting `s.didComplete = true` while `s.continuation` is still `nil`. Line `513` then stores `continuation` after completion has already fired, leaking the continuation and hanging `await downloader.download(from:)` indefinitely. Additionally, `urlSession(_:didBecomeInvalidWithError:)` is not implemented and there is no maximum DMG download size limit.
- **Minimal Targeted Fix:**
  Store an optional `pendingResult: Result<URL, Error>?` in `State` (and `cancelled: Bool`). Inside `withCheckedThrowingContinuation`, acquire `state.withLock`: if `s.didComplete` (or `s.cancelled`), immediately resume the continuation with `s.pendingResult ?? .failure(CancellationError())` without storing it or calling `task.resume()`. Implement `urlSession(_:didBecomeInvalidWithError:)` calling `finish(with: .failure(...))`, and abort downloads exceeding a reasonable size cap (e.g., 512 MB) in `didWriteData`.
- **Regression Risk:** None. Eliminates a strict concurrency hang without altering successful download behavior.

---

### 12. Packaging Script Leaked DMG Mount on Parse Failure & Non-Atomic `dist/` Publishing

- **Location:** `scripts/package-dmg.sh:25-34`, `53-60`, `283`, `305-327`, `377-384`
- **Concrete Failure / Exploit Scenario:**
  1. **Leaked disk image mount & deletion while mounted:** `hdiutil attach "$RW_DMG" ... > "$ATTACH_PLIST"` mounts the read-write DMG on line `306`, but `MOUNT_DEV` is not assigned until line `321` after `python3` parses `$ATTACH_PLIST` (`308-319`). If `python3` fails (missing Python, CLT prompt/error, unexpected plist) or an interrupt arrives between lines `306` and `321`, `cleanup()` (`28-33`) sees `MOUNT_DEV=""`, skips `hdiutil detach`, and executes `rm -rf "$TMP_WORK"`—deleting `$RW_DMG` while it is still mounted and leaking an attached `/dev/diskN` device and `/Volumes/Re.Inviska` mount point.
  2. **Destructive pre-clean & unsigned artifact on error:** Line `53` deletes any existing `dist/Re.Inviska.app`, `dist/Re.Inviska-arm64.dmg`, and `.sha256` before building directly into `$APP_BUNDLE` (`dist/Re.Inviska.app`). Because `cleanup()` does not clean `$APP_BUNDLE`, a failure during `iconutil`, `codesign` (`283`), or `hdiutil` leaves a half-built or **unsigned** `dist/Re.Inviska.app` in `dist/`. The script also does not verify `plutil -lint`, `codesign --verify --deep --strict`, or `hdiutil verify` before completing.
- **Minimal Targeted Fix:**
  1. Mount `$RW_DMG` to a dedicated directory inside `$TMP_WORK` (e.g., `MOUNT_POINT="$TMP_WORK/mnt"`, `mkdir -p "$MOUNT_POINT"`, `hdiutil attach "$RW_DMG" -readwrite -noverify -noautoopen -mountpoint "$MOUNT_POINT" -plist > "$ATTACH_PLIST"`), and in `cleanup()` detach by `"$MOUNT_DEV"` if set, otherwise attempt `hdiutil detach "$MOUNT_POINT" -force` if mounted, *before* `[[ -n "${TMP_WORK:-}" ]] && rm -rf "$TMP_WORK"`.
  2. Assemble and `codesign` the `.app` bundle inside `$TMP_WORK/Re.Inviska.app`, run `plutil -lint`, `codesign --verify --deep --strict`, and `hdiutil verify` on the staged `.dmg`, and move the verified artifacts into `$DIST_DIR` only at the end.
- **Regression Risk:** Low. Note that Finder's AppleScript styling (`tell disk ...`) should be verified against a custom `-mountpoint` (Finder may not expose a disk under `tell disk` unless mounted under `/Volumes`; if keeping `/Volumes`, parse `$ATTACH_PLIST` directly inside `cleanup()` as a fallback when `MOUNT_DEV` is empty).

---

### 13. Unvalidated `VERSION` XML Interpolation in `Info.plist` & Unquoted AppleScript Heredoc in `package-dmg.sh`

- **Location:** `scripts/package-dmg.sh:16-23`, `62-86`, `347-371`
- **Concrete Failure / Exploit Scenario:**
  1. `VERSION` is derived from CLI `$1`, `VERSION` env var, or the latest git tag (`16-23`) without format validation or XML escaping, and interpolated verbatim into an unquoted heredoc `cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF` (`62`, `84`, `86`). Any version or git tag containing `&`, `<`, `>`, or unexpected characters generates corrupt XML in `Info.plist`.
  2. Lines `347-371` expand `${VOLUME_DISK_NAME}` directly inside an unquoted `osascript <<APPLESCRIPT` string literal (`tell disk "${VOLUME_DISK_NAME}"`). Any quote (`"`), backslash (`\`), or newline in `VOLUME_DISK_NAME` breaks AppleScript quoting or injects arbitrary AppleScript statements.
- **Minimal Targeted Fix:**
  1. Validate `VERSION` right after line `23`: `[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}(-[0-9A-Za-z.-]+)?$ ]] || { echo "Invalid VERSION: $VERSION" >&2; exit 1; }`, and run `plutil -lint "$APP_BUNDLE/Contents/Info.plist"` after generating it.
  2. Pass `VOLUME_DISK_NAME` as an argument to a single-quoted heredoc:
     ```bash
     osascript - "$VOLUME_DISK_NAME" <<'APPLESCRIPT' || echo "Note: skipping Finder DMG layout styling (Finder GUI unavailable)."
     on run argv
         set diskName to item 1 of argv
         with timeout of 15 seconds
             tell application "Finder"
                 tell disk diskName
                     ...
                 end tell
             end tell
         end timeout
     end run
     APPLESCRIPT
     ```
- **Regression Risk:** None. Standard semver tags (e.g., `1.0.0`, `1.2.3-beta.1`) pass the regex unchanged, and single-quoted AppleScript `argv` works identically on all macOS versions.

---

## Verified Safe (No Action Required)

- **Null bytes (`\0`) in metadata:** `FilenameFormatter.sanitize(_:)` strips `U+0000` via `CharacterSet.controlCharacters`.
- **Track file extensions (`codec_id`):** `CodecExtensionMapper.fileExtension(for:)` returns only hardcoded lowercase ASCII strings (fallback `"bin"`), never raw untrusted `codec_id` values.
- **Direct process execution:** Subprocesses in `ProcessRunner`, `MKVExtractRunner`, `MKVMergeInspector`, and `MKVToolNixInstallerService` pass direct `Process.arguments` arrays (never `/bin/sh -c`).
- **Single-child stdout/stderr pipe draining:** `ProcessRunner` attaches both `readabilityHandler`s before `process.run()` and closes parent write handles afterward, avoiding the classic `waitUntilExit()` pipe-buffer deadlock (remaining hang risk is grandchild FD inheritance, covered in Finding #6).
- **Log entry count cap:** `AppViewModel.logs` is already bounded to 2,000 entries (`AppViewModel.swift:888-890`); only per-entry byte size and `MKVExtractRunner.Diagnostics` are unbounded (covered in Finding #9).
- **Shell strict mode & path quoting:** `scripts/package-dmg.sh` sets `set -euo pipefail` and quotes filesystem path expansions properly.
