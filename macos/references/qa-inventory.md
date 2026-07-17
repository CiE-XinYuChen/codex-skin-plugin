# QA inventory — Codex Skin Plugin 1.3.1

This is the acceptance checklist for the new `codex-skin-plugin` release line. Reports from the former Dream Skin repository are not evidence for this release.

## Required user-visible behavior

1. Chat, ChatGPT Work, and Codex are detected independently and keep their native controls and interaction.
2. Work / Codex home routes show the selected image as an independent banner. Normal pages use the same image as a restrained background behind live native content.
3. The Chat surface receives a themed panel without replacing its native composer, model picker, close button, or resizable layout.
4. Light and dark appearance use separate readable palettes. Switching appearance or product surface reapplies the active theme without editing the official application.
5. Sidebar, navigation, messages, approvals, project selector when present, attachments, composer, menus, hover, focus, keyboard input, and window resizing remain native and interactive.
6. Decorative layers use `pointer-events: none`; no screenshot or raster UI is used as an overlay.
7. Route changes and renderer reloads reapply the current theme while the verified injector runs.
8. The official application signature and `app.asar` remain unchanged. Restore removes live DOM/CSS and closes the themed CDP session after restart.
9. Applying from the preview card changes the active theme without typed confirmation. If hot apply is unavailable, the same card displays “Later / Restart safely and apply”; its separate one-use confirmation launches the fixed manifest-verified external handoff without a Desktop `.command` double-click, and the original task never claims to survive the host restart.

## Isolated automated checks

`tests/run-tests.sh` covers:

- shell / JavaScript syntax and TypeScript compilation;
- payload construction for the bundled and an isolated custom theme;
- Chat / Work / Codex surface markers plus light / dark theme data;
- strict theme-pack schema, artwork re-encoding, hashes, import isolation, privacy disclosure, and invalid-package rejection;
- transactional AI preview / apply / undo behavior, idempotent hot-apply retry, card error handling, state-bound one-use restart grants, same-process and cross-process mutation locking, and failure rollback;
- exact install / restore round-trip for saved TOML values while preserving unrelated values;
- exact release-manifest checks that reject extra files, symlinks, and tampering;
- empty-`HOME` recovery, isolated doctor checks, MCP stdio contracts, and plugin manifest contracts;
- production guards for official app signature validation, loopback-only CDP ownership, and scoped quarantine removal.

These isolated checks do not replace the live matrix below.

## What the live verifier enforces

- injected version is `1.3.1`, plugin CSS and decorative chrome are present, and decoration is non-interactive;
- native sidebar and composer are visible and there is no horizontal document overflow;
- product / surface markers are one of Chat, Work, or Codex and the native mode switch remains visible;
- Chat has a visible native dialog and composer;
- when a home route is present, the live banner is at least 280×120;
- zero to six visible native suggestion cards are accepted because current ChatGPT builds may omit them;
- the project selector is reported for manual inspection but is optional because its markup and availability vary by build.

## Required live matrix

Run Verify separately after manually selecting each current surface and appearance. Save distinct JSON results and screenshots; do not infer one cell from another.

| Appearance | Chat | Work | Codex |
| --- | --- | --- | --- |
| Light | `pass: true` + screenshot | `pass: true` + screenshot | `pass: true` + screenshot |
| Dark | `pass: true` + screenshot | `pass: true` + screenshot | `pass: true` + screenshot |

For Work and Codex, inspect both the home route and one normal task page. For Chat, check its native composer, model picker, close action, and width-resize control. Also test a narrower window, menus, focus outlines, scrolling, attachments, and task interaction.

## Release signoff

- Run `tests/run-tests.sh` successfully.
- Install from a clean extracted copy with no global Node.js.
- Complete install → live matrix → reload verify → restore → reinstall.
- Confirm `codesign --verify --deep --strict /Applications/ChatGPT.app` succeeds before and after testing.
- Confirm the official `.app`, `app.asar`, and signature were never modified.
- Build the ZIP, publish its SHA-256 through a trusted release channel, extract the actual ZIP, and reverify its exact internal manifest.
- Record any external blocker honestly. An invalid or modified local ChatGPT.app signature is a failed environment prerequisite, not a reason to weaken the guard.
