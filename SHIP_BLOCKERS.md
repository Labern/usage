# Ship blockers

`./build_app.sh --production` refuses to build while any item below is unticked.
Tick an item (`- [x]`) only once it is fixed and Labern has seen it.

- [ ] **Credits: redesign how they're shown.** The current "Credits £11.50/£50" line in the
  popover is a stopgap Labern called crude (2026-12-03). It is hidden by default
  (Settings › Developer › Developer mode, stored as `showCredits`, off). Design a proper
  presentation, or remove the line, before shipping.
