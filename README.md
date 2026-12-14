# Freefall

A native macOS, local-first desktop assistant inspired by Skydive. This is a new Swift implementation, not a wrapper around the previous Python prototype.

## Run on an Apple Silicon Mac

Requires macOS 14+, Swift 6 (Xcode 16 or newer), and Splash. Use the existing Splash installation if you already have one. In one terminal:

```sh
brew install incoai/tap/splash
splash serve --model mlx-community/Qwen4-35B-A3B-4bit --idle-release off --max-cache-disk 0
```

In the project directory, in another terminal:

```sh
swift test
./scripts/build-app.sh
open dist/Freefall.app
```

The build script creates and ad-hoc signs a real app bundle so macOS can associate privacy permissions with it. It does not install anything in /Applications. Grant Screen Recording on first instruction, microphone and Speech Recognition on first voice input, and Accessibility from the Freefall menu bar icon for computer control. Restart the app if macOS requires it. The global shortcut monitor may also require Accessibility or Input Monitoring. Control+Space can conflict with the system input source shortcut; the menu bar provides a fallback.

## Try it

1. Open System Settings or another non-sensitive application on the main display.
2. In the top-centre Freefall panel, enter `Circle the search box` and press Return or the arrow. A blue, click-through desktop annotation should appear if Qwen4 locates the box.
3. Try `Click the search box`. Review the proposed marker and approve the action. Freefall requests another frame to check the result and may propose another action. Every mutating action needs its own approval.
4. Click the microphone and speak. Partial speech appears in the same text field. Click the arrow to submit. Speech recognition explicitly requires on-device support and never falls back to cloud transcription.
5. Stop cancels the current task and invalidates pending actions. Double Esc also stops if the keyboard monitor has permission. Control+Space or the menu bar hides the panel and stops capture; the X does the same. Clear removes annotations.

## Design

- Borderless, nonactivating, draggable dark SwiftUI panel; AppKit handles global window layering and shortcuts. Original Freefall visual identity; not a pixel-perfect replica of Skydive.
- ScreenCaptureKit requests up to 30 FPS on the primary display, excluding Freefall's own application. Latest-frame JPEG encoding is capped at 8 Hz and 1600px width. Capture begins with the first submitted instruction and continues until hiding/quitting. No screenshot file is written.
- AVAudioEngine and Apple's SFSpeechRecognizer provide partial on-device transcripts, with explicit submit. No recorded audio file is written.
- Splash is accessed directly over loopback HTTP with typed action responses and a strict JSON Schema. The HTTP client rejects redirects, malformed or truncated actions and invalid coordinates. It sends one frame per inference turn; the model does not continuously see video or listen to audio. No API key is used. The default server port is 8000.
- Core Graphics dispatches individually approved click, literal typing, and scroll actions. No keyboard shortcuts, terminal tool, clipboard or shell execution are provided. An action is rejected if the frontmost app or display has changed, its source frame is older than 30 seconds, or the latest JPEG differs from the source frame. Exact image comparison is deliberately conservative and may reject harmless changes, such as animations. Visual equality cannot prove semantic safety. Review actions before approval.
- Session generation tokens and a twelve-step cap prevent stale inference results and unbounded loops. Stop cancels the HTTP task; whether Splash releases inference compute immediately depends on the server. A dispatched OS event cannot be undone.
- Bounded in-memory conversation history retains the last eight exchanges or 16 MiB of JPEGs, whichever is smaller. Hide or select New conversation to discard it. Exact assistant content and prior frames are replayed to enable Splash prefix reuse. Start Splash with the disk cache disabled as shown above. No persistent Freefall conversation or frame log. Splash itself may retain its own caches according to its settings. Do not capture sensitive screens without reviewing those settings.

## Verification

Swift 6.2.1 on Linux: five original Swift Testing tests passed, covering action validation, coordinate bounds, cancellation/step limit, structured response decoding, and request construction. The macOS-only code cannot be type-checked or run on Linux. The provided GitHub Actions workflow runs the full build on macOS when pushed to a repository; it has not been executed here. The core and tests use Swift 6 language mode; the AppKit adapter uses Swift 5 language compatibility with the Swift 6 compiler pending macOS concurrency validation.

Not implemented: genuine streaming multimodal inference, speculative inference on partial speech, speech output, cursor animation/interpolation, drag and keyboard shortcut actions, multi-display targeting, adjustable action speed, or pixel-perfect visual matching. No live Splash or macOS integration test has been performed.

References: [Skydive](https://openai.com/index/meet-skydive/), [Skydive controls](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac), [Splash](https://github.com/incoai/splash), [Splash API](https://github.com/incoai/splash/blob/main/docs/api.md).

## Settings and takeover

The gear button exposes three action speeds, annotation colors, three global shortcut choices and persistent custom instructions. Settings are saved in UserDefaults; conversation and images are not. The animated system cursor and literal typing are cancellable between events. Global human keyboard/mouse input interrupts execution (subject to macOS event-monitor permissions); Freefall does not automatically resume. All mutations still require approval. The navigation-key allowlist excludes arbitrary shortcuts and Return. Rectangle and note annotations and model-requested clear are supported; only one annotation exists at a time.

## Early voice inference

Speech updates start speculative inference after 450 ms without a transcript revision. A newer revision cancels the old request and invalidates its pending action. Guidance may appear before the utterance is final; desktop mutations remain pending until approved. Explicit submission or a final speech recognition result promotes an exact matching preview instead of rerunning it. Muting cancels speculative work. This approximates conversational responsiveness using discrete transcript revisions, not direct model audio tokens. macOS speech endpointing and Splash latency remain to be measured.
