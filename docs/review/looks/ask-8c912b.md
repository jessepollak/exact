Looked: before/after iOS Simulator pictures, light mode, iPhone 18 Pro on iOS 27.2, in .tmp/looks/ against the bar: pass

- App: a small Contract app with wrapped inline-code pills in a selectable paragraph and a label at line height 24, a selectable paragraph at the default line height, and a clamped one.
- Before (`ask-8c912b-before.png`, 929cf5e757's SelectableParagraph.swift): the selectable text at line height 24 climbs about 3pt per wrapped line. Its last pill sits empty below the text.
- After (`ask-8c912b-after.png`): every pill sits on its text, and the selectable paragraph matches the label line for line.
- Unchanged in both: the label, the default line height, and the clamped paragraph, which shows one line in a two-line box.
