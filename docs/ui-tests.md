# UI Tests

`mankaiUITests` includes `ScreenshotUITests`, an XCUITest suite that drives the app through its main screens and saves Light and Dark PNG screenshots to a specified output directory.

## Requirements

- A Custom Server sync endpoint reachable from the simulator (with credentials in the URL query string, e.g. `https://example.com/api?username=<user>&password=<pass>`).
- The synced account should provide a source containing at least one readable and downloadable title and chapter.
- A direct HTTP(S) URL (or path on the same server) to a `.cbz` archive for the Files import flow.

## Environment Variables

All test inputs are passed via environment variables (prefix with `TEST_RUNNER_` when running through `xcodebuild`):

| Variable                              | Required | Description                                                                                 |
| :------------------------------------ | :------- | :------------------------------------------------------------------------------------------ |
| `MANKAI_SERVER_URL`                   | Yes      | Custom Server sync API URL including `username` and `password` query parameters.            |
| `MANKAI_SCREENSHOT_OUTPUT_DIR`        | Yes      | Output directory where `light/<scene>.png` and `dark/<scene>.png` are saved.                |
| `MANKAI_SOURCE_ID`                    | Yes      | Plugin ID of the synced source to browse and inspect.                                       |
| `MANKAI_MANGA_ID`                     | Yes      | ID of the target title in that source.                                                      |
| `MANKAI_MANGA_TITLE`                  | Yes      | Display title of the target manga (used for search and history checks).                     |
| `MANKAI_CHAPTER_ID`                   | Yes      | ID of the target chapter to open, download, and export.                                     |
| `MANKAI_CBZ_URL` or `MANKAI_CBZ_PATH` | Yes      | Full URL to a `.cbz` file, or a path resolved against `MANKAI_SERVER_URL`'s origin.         |
| `MANKAI_ORIENTATION`                  | No       | Device orientation: `portrait`, `landscapeLeft`, `landscapeRight`, or `portraitUpsideDown`. |
| `MANKAI_HINGE_ANGLE`                  | No       | Hinge angle for foldable simulators: `open`, `closed`, or degrees (e.g. `180`).             |

## Running

Start from a clean app state on a booted simulator (optional):

```sh
xcrun simctl uninstall <SIMULATOR_UDID> app.mankai
```

Run the test with `xcodebuild`:

```sh
TEST_RUNNER_MANKAI_SERVER_URL="http://localhost:3000/api?username=<user>&password=<pass>" \
TEST_RUNNER_MANKAI_SCREENSHOT_OUTPUT_DIR="/abs/path/to/output" \
TEST_RUNNER_MANKAI_SOURCE_ID="<source-id>" \
TEST_RUNNER_MANKAI_MANGA_ID="<manga-id>" \
TEST_RUNNER_MANKAI_MANGA_TITLE="<manga-title>" \
TEST_RUNNER_MANKAI_CHAPTER_ID="<chapter-id>" \
TEST_RUNNER_MANKAI_CBZ_PATH="/files/sample.cbz" \
TEST_RUNNER_MANKAI_ORIENTATION="portrait" \
xcodebuild test \
  -project mankai.xcodeproj \
  -scheme mankai \
  -configuration Debug \
  -parallel-testing-enabled NO \
  -destination "platform=iOS Simulator,id=<SIMULATOR_UDID>" \
  -only-testing:mankaiUITests/ScreenshotUITests/testCaptureScreenshots
```

When running from Xcode directly, set the variables without the `TEST_RUNNER_` prefix in **Edit Scheme → Test → Arguments → Environment Variables**.
