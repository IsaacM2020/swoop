# Swoop

**Talk to your Mac and it happens, often before you finish the sentence.**

Swoop is a small voice agent for macOS. It opens apps, presses buttons, types, scrolls and searches. It starts working out what to do while you are still talking, so there is almost no wait when you stop.

![One request on a timeline: Notes opens while the sentence is still being spoken](docs/timeline.gif)

*"Open Notes and make a new note saying buy milk." Notes opened 0.77 s **before** the sentence ended, the new note came 0.66 s after it, and the words were typed at 1.29 s. Measured with recorded speech, the real speech model and the real AI, on a simulated Mac.*

## The trick: guess ahead

Most voice agents wait for silence, then think, then act. The thinking is the wait you feel.

On every new word, Swoop asks the AI one question: **"If they stopped right here, what would you do?"** The answer is kept. When you really stop, it runs at once. If your next word changes the meaning, it is thrown away.

![Guesses for each partial sentence](docs/guess.png)

A finished part of a sentence can run even earlier. "And" or "then" closes a part. Then either nothing has followed it yet, or two guesses in a row must agree. Only harmless things may run early: opening an app, pressing a safe button, scrolling. Typing, sending and searching wait for the end.

![An "and" closes the first part, so it is safe to do now](docs/early.png)

## It reads a list, not a picture

macOS apps describe their own buttons for screen readers. Swoop turns that into a short numbered list, and the AI answers `press 3`. There are no pixels to miss, and a list is small, so it is quick and cheap.

![A window, the numbered list made from it, and "press 3"](docs/eyes.png)

## The whole machine

![Ears, reflex, brain, gate, hands and eyes in a loop](docs/map.png)

| Part | What it does |
|---|---|
| **Ears** | Speech to text on your Mac, re-read four times a second. Your voice never leaves it. |
| **Reflex** | Plain code for simple sentences: "scroll down", "new tab", "volume 40". No AI, no cost. |
| **Brain** | A fast, cheap model that answers in 15 tiny commands. The first line runs while the rest is still being written. |
| **Gate** | Plain code that checks every action. Sending, buying, deleting and posting need your yes. |
| **Hands** | Presses through Accessibility, so your own mouse pointer stays where it is. |
| **Eyes** | Reads the window again and carries on. |

If three tries change nothing, a stronger model gets a screenshot. That path is built, but has not been tested on a real problem yet.

## What it costs

| Same 12 commands, full-size window | Cost |
|---|---|
| First version | $0.0451 |
| Now | **$0.0009** |

- **Pick the server.** Many companies run the same open model, from about $0.02 to $0.90 per million tokens. "Fastest right now" often picked a dear one.
- **Put what changes last.** Servers charge almost nothing for text they have just read, up to the first change. With the screen first and your words last, about 90% is remembered.
- **Ask once per guess.** In the first real session, 91 of 106 extra calls only said "wait".

Measured on 22 December 2026. Prices move. Swoop counts what it spends and stops at $1 a day.

## The bird

It sits on a wire that moves with your voice, flies to whatever it presses, and hangs upside down when it gets stuck.

![Every look of the bar, light and dark](docs/bar.png)

## Try it

You need an Apple silicon Mac on macOS 15 or later, Xcode or its command line tools, and **your own API key**. No key comes with this repo.

```bash
git clone https://github.com/IsaacM2020/swoop.git
cd swoop
app/get_ears.sh
app/make_app.sh
open ~/Applications/Swoop.app
```

`get_ears.sh` downloads the 243 MB speech model and checks every file.

1. Click the bird in the menu bar, then **Settings and API key**. Paste your key, save, quit Swoop and open it again.
2. Allow Accessibility and the microphone when macOS asks. If Swoop is missing from the Accessibility list, add it with the + button. The rare screenshot step also needs Screen Recording.
3. Press **Control Option S** and talk. Or type in the bar.

To stop it: say "stop", press Esc twice, press Stop, or just move the mouse.

The defaults are for [OpenRouter](https://openrouter.ai). Any OpenAI-style server works if you change `SWOOP_BASE_URL` and the model names. The $1 a day limit needs the server to report prices, or uses a rough estimate.

## Safety and privacy

- It asks before it sends, deletes, buys, submits, or runs something in a terminal.
- It never types passwords or card numbers, and never reads password managers.
- The checks are code, not a request to the AI. A web page can trick a model. It cannot trick an `if`. They work from button names and keys, so an oddly named button can still slip past.
- **What leaves your Mac:** your words, the text of the front window, and the names of your apps, sent to the AI server you chose. Sometimes a screenshot of the window.
- A log of your words and its actions stays on your Mac in `~/Library/Application Support/Swoop/`.

This is an early project that controls a real computer. Watch it while it works.

## What it can't do

- Play a game or follow a video. It reads lists, it doesn't watch.
- Work well in apps that don't describe their buttons, like some design tools.
- Speak. Answers are shown as text.

## For developers

```
app/check.sh                              build
cd app && swift test --parallel           26 tests, no internet
app/.build/debug/Swoop --bench            18 sentences, real AI, simulated Mac (needs SWOOP_API_KEY)
app/.build/debug/Swoop --hear file.wav    real speech and AI, simulated Mac
app/.build/debug/Swoop --do "open Notes"  your real Mac (says no to anything risky)
```

In the last three runs of `--bench`, 53 of 54 sentences came out right.

| File | Job |
|---|---|
| `prompt.txt` | What the AI is told, and the little command language |
| `app/Sources/Swoop/Brain/Session.swift` | The heart: when to ask, what to keep, when to act, when to stop |
| `app/Sources/Swoop/Brain/Gate.swift` | What needs a yes, and what is never done |
| `app/Sources/Swoop/Brain/Model.swift` | Talks to your server, counts the money, reads your settings |
| `bench/race.py`, `bench/servers.py` | Compare models, and compare servers for one model |

## Credits

- Speech model: [Fluid Speech Mini](https://huggingface.co/FluidVoice-Labs/fluid-speech-mini-coreml) by FluidVoice, CC BY 4.0, downloaded separately.
- It runs through [FluidAudio](https://github.com/altic-dev/FluidAudio), Apache 2.0.
- Inspired by OpenAI's Skydive. Not connected to OpenAI.
- Built by Isaac Miranda with Claude Code.

MIT licensed, see [LICENSE](LICENSE).
