# Anthem release notes

Each version's section is shown in the update window, so keep it short and written for the operator.
`publish_release.sh` takes the section whose heading matches the version in Info.plist.

## 1.4.1
- A lower third can use artwork behind the words: a picture or a looping video, see-through around its bar. It shows only while there are words, and the plain bar takes over if the file is missing. Themes that already have artwork show it again.
- Anthem looks for a new version every time it opens and asks whether you want to update. You can say later, or skip that version.

## 1.4.0
- Ask Anthem (the sparkles button): ask for songs, slides, graphics or a whole service order in your own words. Anthem always asks you before the assistant changes the screens, replaces a service or deletes anything. It needs Claude Code on this Mac and is off until you turn it on; what you type and what it reads is sent to Anthropic.
- The model menu in Ask Anthem picks Claude Sonnet (everyday work), Opus (harder jobs) or Haiku (quick ones), even in the middle of a chat.
- Settings › AI Assistant shows whether everything is ready and gives you the line to connect Claude Code, Claude Desktop, Codex, Antigravity, Gemini CLI or any other assistant that supports MCP.
- Anthem now asks you, in its own window, before any outside assistant (Claude Code, Codex, Gemini…) changes the screens, replaces a service or deletes something. Phones and Stream Decks work as before.

## 1.3.2
- "Verse 9" said after a quoted verse now means the chapter just quoted, not the older one still on screen.
- A lower verse of the same chapter heard just after "Jeremiah 25:3" no longer flashes up before the right verse returns.

## 1.3.1
- The About window shows the licence in one short line: "Copyright © 2026 the Anthem authors. MIT OR Apache-2.0."

## 1.3.0
- Anthem for Mac is now open source, under the MIT or Apache-2.0 licence. The code is at github.com/Rtnkr/anthem-source.
- More Bibles built in: World English Bible, Berean Standard Bible, American Standard Version and the Telugu Indian Revised Version, alongside the King James Version.
- The AI assistant can design looping motion backgrounds (it records them to a video and can set them on a theme), read any verse, see what Anthem heard, and start or stop listening.
- The banner saying a screen's display isn't connected is gone; a projector that comes back still picks up again by itself.

## 1.2.0
- Linked Macs pair with a code (Settings › Linked Macs). Type the same code on each Mac; nothing else on the network can change your screens.
- Stream Deck and lighting-desk (OSC) commands are taken from this Mac and the devices you list as trusted.
- A setting Anthem can't read no longer resets all your settings, and folder sync never deletes songs on your other Macs because one Mac's library failed to load.
- Listening tells you when it has stopped hearing, recovers from a lost microphone on its own, and Stop always stops.
- A chapter said on its own ("Mark 5") waits for the verse instead of showing verse 1.
- A projector that's unplugged or wakes from sleep comes back by itself; until then a warning says which screen is missing.
- Deleting a sermon asks first and moves it to the Trash. Removing service items and clearing the Queue or Suggestions can be undone (⌘Z).
- Manual mode no longer moves slides by voice; Restart Timer counts up from now.
- VoiceOver reads the verse, queue and service buttons.

## 1.1.2
- Manual mode is truly manual: verses the mic hears only appear in Suggestions. They no longer change your Selected verse, jump the Bible list or move the screen, and voice commands wait for you too.
- The window no longer jumps up and down: headers stay below the toolbar and verse text is no longer cut off.
- Suggestion cards keep one size, and Program's buttons fit in a narrow column.
- "Colossians chapter one... verse 9 to 10" now suggests Colossians, not the chapter that was on screen.
- Fewer stray paraphrase suggestions while the preacher is talking.

## 1.1.1
- Lower thirds for pictures: a picture slide can carry its own lower-third version. Stream and ATEM outputs show that version over the key colour, while the room screen shows the full picture.
- Lower-third outputs no longer go blank on picture slides that have a lower-third version.

## 1.1.0
- Liquid Glass on macOS 26: the toolbar, buttons and panels use the new look, with a fuller, clearer toolbar.
- NDI output runs off the main thread, so a busy stream never slows the operator window.
- Faster media: picture and video backgrounds are ready before you click them.
- Smoother listening on older and Intel Macs.
- Anthem for Windows 1.1.0 is attached to this release.

## 1.0.1
- Licence and acknowledgements: Anthem is licensed under PolyForm Strict 1.0.0; see Help › Licence & Acknowledgements.

## 1.0
- Shows Bible verses as they are preached: Anthem listens on this Mac and puts the verse up, in English or Telugu.
- Runs on Apple silicon and Intel Macs with macOS 14 Sonoma or later.
- Service plan: songs, slide decks, verses and media in order, with stage timer cues, section loops and 3-second loops.
- Quick Screens: a gallery of ready-made screens (Logo, Blank and your own) beside the Media panel, which shows your folders like Finder.
- Outputs: choose Audience, Stage or Stream / ATEM for each screen, with a transparency colour for chroma key.
- Alerts go only to the screens you choose (the stage screen by default) and never cover the words.
- Themes with an optional box behind the words, and motion backgrounds: drag a picture or video onto a song or deck.
- Studio: sermon notes with a title, key points and the scriptures actually shown.
- Export and import services or your whole library as one file, folder sync between Macs, and linked Macs that show the same verse.
- Phone remote with a live picture, plus Stream Deck, Companion and OSC control.
- AI assistant connector: an assistant can prepare songs, slide decks and the service plan.
