# HelloHex — AI chat + AI keyboard + Hex voice typing (iOS)

Bobby Media Co. Free: no account, no subscription. Built as an unsigned IPA on GitHub Actions (XcodeGen + `xcodebuild CODE_SIGNING_ALLOWED=NO`).

## New in 1.1.0 — type fast, with live correction

- **Fast typing:** keys type on touch-down with an instant pop and a prepared haptic (optional click), rolling multi-touch never drops a letter, hold delete to repeat and speed up, swipe left on delete to remove whole words, double-space for a period, auto-capitals.
- **Live writing check (strip above the keys):** it updates as you type. Red chips are spelling and blue chips are grammar or clarity, shown as `original → fix`. Tap a chip to swap just that word in place.
- **Offline rules after every word:** a/an, i → I, its/it's, your/you're, there/their/they're, repeated words, capitals after a period, he don't / they was, double spaces, missing apostrophes (dont → don't), comma spacing, and common Nigerian-English phrasing rewritten as standard English (borrow me → lend me, next tomorrow → the day after tomorrow…).
- **AI sentence check (optional):** when a sentence ends, or after a 1.2 s pause, the sentence is checked with your Groq key, or the free AI when there's no key. The result is shown as a ✨ chip and is never applied unless you tap it.
- **Issue badge → Fix all:** tap the count to preview the whole text corrected, then tap Fix all. Undo puts it back.
- **Next-word prediction:** after a space, from a bigram list plus words you often type next (learned on this iPhone only).
- Turn the strip or the AI check off in the keyboard settings (long-press ✨).

## What's inside
**Keyboard (com.bobbymedia.hellohex.keyboard)**
- Fast typing: touch-down keys, swipe typing, autocorrect on space (backspace to undo), suggestions, emoji panel.
- ✨ AI tools (results replace the field, Undo + "New version"): Magic, Reply (answers exactly what's in the field), Rewrite, Fix grammar, Tone (14 tones), Translate, Expand, Shorten, Summarize, Paraphrase, Emojify, Continue, Ask AI, Write for me.
- Hex key voice, recorded inside the keyboard: tap to start/stop or hold to talk; waveform + timer + ✕/✓; live words while you talk; the clean text replaces the field.
- Voice styles: Polished, Casual, Notes, As said. Spoken punctuation, "first … second …" lists, "3pm, actually 4pm" self-corrections, your word list, translate what I say, history.
- Long-press ✨ for keyboard settings, including "Paste Groq key or settings" (free Apple IDs strip App Groups).

**App (com.bobbymedia.hellohex)**
- Chat: Hello AI-style assistant with personas (Homework Helper, Math/History Tutor, Writing Assistant, Business Coach, Personal Coach, Personal Trainer, Coding), chat history, voice input, free image generation.
- Voice: Hex-style recorder with on-device Whisper (WhisperKit, app only) or Apple speech, styles, translate, My words, history, keyboard voice backup session.
- Keyboard setup, Copy settings for keyboard, Settings (free Groq key, engine order).

AI order: Apple on-device → your free Groq key (llama-3.3-70b → 8b) → free no-key Pollinations → offline rules. All output is standard English; Nigerian English and Pidgin are understood for voice.

Credits: see THIRD_PARTY_NOTICES.md.
