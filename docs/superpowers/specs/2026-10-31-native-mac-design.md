# Native Mac shell for Euthus

**Intent.** Make Euthus feel like a Mac app, per Apple's "Designing for macOS" guidance and the apple-design skill: system structure (sidebar, toolbar, inspector), every command in the menu bar with shortcuts, resizable regions, less modality, system typography and colour, following the system appearance. Supersedes the chrome parts of the Console layout spec; keeps its information design (Preview + Program, one TAKE, red = on air, Suggestions/Queue/Transcript).

**Goals.** NavigationSplitView with sidebar + inspector; native toolbar with TAKE prominent, ON AIR red toggle, BLACK, CLEAR, Alerts, inspector toggle; Output and View menus with shortcuts; VSplitView between monitors and browser; Settings scene (⌘,) with the six pages as tabs; Studio and Theme Designer as windows; semantic system colours and text styles; follows light/dark.

**Non-goals.** AppState engine, output rendering, Slides/Songs/Theme Designer internals, the raw key monitor for unmodified keys (digits, arrows, Return, Esc, Tab, L).

**Decisions (user).** Follow system appearance. Studio and Themes become windows. Outputs, Alerts, Help, Lexicon stay sheets.

**Approaches considered.** (1) Re-skin the custom chrome with system colours only — cheap, still not a Mac app. (2) **Chosen:** native shell + one-place token swap so all six UI files adapt. (3) Rewrite every view with native controls and text styles — large; Settings/Slides/Theme Designer keep their point sizes for now.

**Colour.** `UI.*` tokens become semantic: bg = windowBackground, panel = controlBackground, raised = primary 6%, stroke = separator, accent = Color.accentColor, live = .red, dim = .secondary, selected = primary 10%. Prominent pills become `.borderedProminent`. Red appears only on ON AIR, the Program border, the on-air verse marker and the Listening state.

**Keyboard.** Output menu: Take ⌘↩, On Air ⌘L, Black ⌘B, Clear ⌘K, Next ⌘], Previous ⌘[, Alerts ⇧⌘E. View: Inspector ⌥⌘I; Sidebar is the system ⌃⌘S. Window: Studio ⌘1? no — Studio ⇧⌘S, Theme Designer ⇧⌘T. Help: Euthus Help.

**Left to the builder.** Exact toolbar grouping, inspector width, sidebar icons.
