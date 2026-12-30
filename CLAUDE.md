# Working on this repository

## Commits
- Subject in the imperative, at most 72 characters, naming the change: `Fix caret position after programmatic text changes`.
- Add a body only when the reason isn't obvious from the diff. Describe the code, never the conversation or request that led to it.
- No `Co-Authored-By` trailers, no "Generated with" lines, no mention of AI tools as authors. This applies to pull requests too.
- One logical change per commit.

## Comments
- Explain why the code is the way it is: constraints, invariants, platform behaviour. Don't restate what it does.
- No notes to a reader of the chat, no "as requested", no history of earlier attempts, no commented-out code.

## Documentation
- Professional and specific: what it does, how to install, use and build it. Every claim is true of the current code.
- No marketing filler, no emoji headings, no feature lists padded with adjectives, no comparisons with other products.
- Screenshots come from the real app with demo data. No user names, host names, addresses or accounts in them.

## Design
- Native controls and Liquid Glass; continuous corners, concentric with their container.
- Monochrome, the logo and agents' marks included; colour is for status.
- The dot X is for loading only, and the dot sphere for an agent at work, in the title of its terminal.
- As a title, the name is always the text logo artwork, not typeset text.
- Every animation can be interrupted, stops when hidden and respects Reduce Motion.

## Build and test
- `bash scripts/test.sh` runs the checks against a private server; `scripts/catalyst.sh` runs the app on a Mac.
- `Protocol.swift`, `Block.swift`, `BlockView.swift`, `Changes.swift`, `TerminalContract.swift`, `KeyChord.swift`, `Arrangement.swift` and `TransferNews.swift` in `Sources/CxCore` are copies from conterm-x, the last two of its `Layout.swift` and `Transfer.swift`. Change them there first, then copy them.

## Version
- Raise the version with every change to the app, in the same piece of work: `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `ContermX.xcodeproj/project.pbxproj`, each in both configurations.
- `MARKETING_VERSION`: the last number for fixes, the middle one for new features. `CURRENT_PROJECT_VERSION` goes up by one every time and never back.
- Documentation, tests and scripts alone don't need it.
- Raise it before `scripts/ipa.sh`, so that no two packages with different code have the same version.
