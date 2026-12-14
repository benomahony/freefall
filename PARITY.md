# Skydive parity

Source: [OpenAI announcement](https://openai.com/index/meet-skydive/) and [macOS help](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac). Status is implementation, not verified end-to-end behavior.

| Feature | Status |
|---|---|
| Floating draggable panel, text and voice | Implemented; native verification pending |
| Continuous capture, discrete visual inference | Implemented; native verification pending |
| Follow-ups and cached visual history | Implemented; native verification pending |
| Point/circle/text guidance | Implemented; native verification pending |
| Click/type/scroll with review | Implemented; native verification pending |
| Stop and double Escape | Implemented; native verification pending |
| On-device partial speech, early inference | Implemented debounced speculative inference, final promotion and revision cancellation; native verification pending |
| Human takeover while executing | Implemented cancellation; native verification pending; automatic resume missing |
| Configurable shortcuts, custom instructions, action speed | Implemented; three shortcut presets; native verification pending |
| Rich drawings, notes, dismiss individual overlays, style customization | Partial: rectangle/note/clear and four annotation palettes |
| Drag, keyboard navigation, multi-display, accessibility grounding | Partial: navigation key allowlist |
| Risk-based execution with independent safety checks | Missing |
| Continuous model-native audio/video tokens | Blocked by documented Splash request API; approximate with discrete frames and ASR |
| Reaction latency and task success comparable to Skydive | Unmeasured |

Acceptance: macOS build/test green, native permission and UI smoke tests, deterministic action-gate tests, local Qwen4 end-to-end traces, task-success and latency measurements. Cloud subscription/usage integration is intentionally out of scope.
