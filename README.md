# HelloHex — AI chat + AI keyboard + Hex voice typing (iOS)

Bobby Media Co. Free: no account, no subscription. Built as an unsigned IPA on GitHub Actions (XcodeGen + `xcodebuild CODE_SIGNING_ALLOWED=NO`).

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
