# Swoop

**Talk to your Mac. It moves before you finish the sentence.**

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/hero-dark.svg"><img src="docs/hero-light.svg" alt="The Swoop bar. The sentence is still being spoken and Notes is already open."></picture>

A small voice agent for macOS. It opens apps, presses buttons, types, scrolls and searches. Bring your own API key.

## How it's fast

On every new word, Swoop asks the AI: *if they stopped right here, what would you do?* When you stop, the answer is usually ready.

<picture><source media="(prefers-color-scheme: dark)" srcset="docs/timeline-dark.svg"><img src="docs/timeline-light.svg" alt="Notes opens 0.99 seconds before the sentence ends. The new note comes 1.03 seconds after it, and the words are typed at 1.68 seconds."></picture>

<sub>Middle of three runs: a computer voice, the real speech model and the real AI, on a simulated Mac. Measured on v0.3.</sub>

It reads the window as a short list of its buttons, not as a picture. That keeps it quick and cheap.

## What's new in v0.4

- **It sees what you see.** The AI gets the controls that are visible right now, and can search the rest of the page and the menus. Clicks land far more often.
- **Long jobs.** "Compare these three countries and tell me which is the most crowded." It plans, takes notes across sites, and checks its answer before it tells you.
- **Always listening.** Leave the mic on and say "Swoop, ...", or just give a clear order. Right after a request you can carry on without the name.
- **Better hearing.** When two hearings of a sentence disagree, the AI gets both, plus what is on screen.
- **A new look.** New logo, app icon and pointer.

## How each version feels

- **v0.1** Exciting but clumsy. It scrolled the wrong way and cost far too much.
- **v0.2** Fast and nearly free. Good at one simple thing at a time, easily thrown by noise.
- **v0.3** Calm and reliable for apps, tabs and typing. Still guessing on busy web pages.
- **v0.4** Knows what you are looking at, and can go off and research for a minute or two. Always listening is new, and some websites still get it stuck.

## Install

You need an Apple silicon Mac, macOS 15 or later, and Xcode or its command line tools.

```bash
git clone https://github.com/IsaacM2020/swoop.git
cd swoop
app/get_ears.sh
app/make_app.sh
open ~/Applications/Swoop.app
```

1. Click the S in the menu bar, choose **Settings and API key**, paste your key, then quit and reopen Swoop.
2. Allow Accessibility and the microphone.
3. Press **⌃⌥S** and talk. Drag the bar wherever you like.
4. Want it always on? Menu bar S, then **Always listening**.

To stop it, say "stop", press Esc twice, or move the mouse. The defaults are for [OpenRouter](https://openrouter.ai); any OpenAI-style server works.

Optional: if FluidAudio's `parakeet-ultra` model is already in `~/Library/Application Support/FluidAudio/Models/`, Swoop also uses it to read each finished sentence a second time.

## Safety

- It asks before it sends, posts, deletes, buys, or closes a whole window.
- It never types passwords or card numbers.
- These checks are plain code, so a web page can't talk its way past them. They go by button names, so an oddly named button can still slip through.
- Your voice stays on your Mac. Your words, the front window's text and your app names go to the AI server you chose, and now and then a screenshot.
- With Always listening on, a sentence that sounds like an order, or that comes within 20 seconds of a request, is sent with the window's title to Jev, a small decision model, to work out who it was for. This needs OpenRouter; with other servers only sentences with the name "Swoop" count. Everything else you say stays on your Mac.

It controls a real computer and it is early. Watch it while it works.

## Limits

It can't play games or follow a video, it struggles in apps that don't describe their buttons, and it answers in text, not speech.

<details><summary><b>For developers</b></summary>

```
app/check.sh                                 build
cd app && swift test                         no internet needed
app/.build/debug/Swoop --eval out.json       54 tasks on a pretend Mac (needs SWOOP_API_KEY)
app/.build/debug/Swoop --do "open Notes"     your real Mac; says no to anything risky
```

| File | Job |
|---|---|
| `prompt.txt` | What the AI is told |
| `app/Sources/Swoop/Brain/Session.swift` | When to ask, act and stop |
| `app/Sources/Swoop/Brain/Address.swift` | Always listening: was that for Swoop? |
| `app/Sources/Swoop/Brain/Gate.swift` | What needs a yes |
| `app/Sources/Swoop/Brain/Model.swift` | The AI server, the cost, your settings |
| `app/Sources/Swoop/Eval.swift` | The exam |

</details>

## Credits

Speech model: [Fluid Speech Mini](https://huggingface.co/FluidVoice-Labs/fluid-speech-mini-coreml) by FluidVoice (CC BY 4.0), run with [FluidAudio](https://github.com/altic-dev/FluidAudio) (Apache 2.0). Inspired by OpenAI's Skydive, not connected to OpenAI. Built by Isaac Miranda with Claude Code. [MIT](LICENSE).
