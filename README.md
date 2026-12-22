# Swoop

**Talk to your Mac. It moves before you finish the sentence.**

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.svg"><img src="docs/hero-light.svg" alt="The Swoop bar. The sentence is still being spoken and Notes is already open."></picture>

A small voice agent for macOS. It opens apps, presses buttons, types, scrolls and searches. Bring your own API key.

## How it's fast

On every new word, Swoop asks the AI: *if they stopped right here, what would you do?* When you stop, the answer is usually ready.

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/timeline-dark.svg"><img src="docs/timeline-light.svg" alt="Notes opens 0.99 seconds before the sentence ends. The new note comes 1.03 seconds after it, and the words are typed at 1.68 seconds."></picture>

<sub>Middle of three runs: a computer voice, the real speech model and the real AI, on a simulated Mac.</sub>

It reads the window as a short list of its buttons, not as a picture. That keeps it quick and cheap.

## Scoreboard

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/scoreboard-dark.svg"><img src="docs/scoreboard-light.svg" alt="Tasks right: v0.1 93%, v0.2 91%, v0.3 98%. Wait: 0.12, 0.22 and 0.26 seconds. Cost of 100 orders: 31.5, 0.9 and 0.7 cents."></picture>

Every version sits the same 54 tasks. v0.3 gets more right for less money, and waits slightly longer. All results, and what the test can't tell you, are in [`bench/scoreboard`](bench/scoreboard): download `scoreboard.html` and open it.

## Install

You need an Apple silicon Mac, macOS 15 or later, and Xcode or its command line tools.

```bash
git clone https://github.com/IsaacM2020/swoop.git
cd swoop
app/get_ears.sh
app/make_app.sh
open ~/Applications/Swoop.app
```

1. Click the swallow in the menu bar, choose **Settings and API key**, paste your key, then quit and reopen Swoop.
2. Allow Accessibility and the microphone.
3. Press **⌃⌥S** and talk. Drag the bar wherever you like.

To stop it, say "stop", press Esc twice, or move the mouse. The defaults are for [OpenRouter](https://openrouter.ai); any OpenAI-style server works.

## Safety

- It asks before it sends, posts, deletes, buys, or closes a whole window.
- It never types passwords or card numbers.
- These checks are plain code, so a web page can't talk its way past them. They go by button names, so an oddly named button can still slip through.
- Your voice stays on your Mac. Your words, the front window's text and your app names go to the AI server you chose, and now and then a screenshot.

It controls a real computer and it is early. Watch it while it works.

## Limits

It can't play games or follow a video, it struggles in apps that don't describe their buttons, and it answers in text, not speech.

<details><summary><b>For developers</b></summary>

```
app/check.sh                                 build
cd app && swift test                         38 tests, no internet
app/.build/debug/Swoop --eval out.json       the scoreboard's exam (needs SWOOP_API_KEY)
app/.build/debug/Swoop --do "open Notes"     your real Mac; says no to anything risky
```

| File | Job |
|---|---|
| `prompt.txt` | What the AI is told |
| `app/Sources/Swoop/Brain/Session.swift` | When to ask, act and stop |
| `app/Sources/Swoop/Brain/Gate.swift` | What needs a yes |
| `app/Sources/Swoop/Brain/Model.swift` | The AI server, the cost, your settings |
| `app/Sources/Swoop/Eval.swift` | The exam |

</details>

## Credits

Speech model: [Fluid Speech Mini](https://huggingface.co/FluidVoice-Labs/fluid-speech-mini-coreml) by FluidVoice (CC BY 4.0), run with [FluidAudio](https://github.com/altic-dev/FluidAudio) (Apache 2.0). Inspired by OpenAI's Skydive, not connected to OpenAI. Built by Isaac Miranda with Claude Code. [MIT](LICENSE).
