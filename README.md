# phota

A photo app for the Mac, run by a frog.

**[Meet the frog](https://nesbesss.github.io/phota/)** or **[download Phota](https://github.com/Nesbesss/phota/releases/latest/download/Phota.zip)**

![A wall of pixel photos around a frog. Someone asked for cats, and the frog holds one up.](docs/ask.png)

Phota opens full screen, and there's a frog. Click it, and it breathes in every photo and video on your Mac and blows them out as one big wall. From then on you just ask: *cats*, *the sea at night*, *that birthday cake*.

The frog can do more than photos:

- **Music.** Type a song and it plays in Spotify or Apple Music. No extra login.
- **Cards.** Ask for the weather, your trains or a shopping list and it makes a card. Keep the ones you like, and drag them where you want.
- **Your day.** Say *what's on today* and your calendar is on a card. The frog croaks five minutes before something starts.
- **Games.** *Play snake*, right on a card. Or make one up: *a game where a cat jumps over boxes*.
- **Swapping cards.** Give a card to a friend. It becomes a picture, and when they drop that on their Phota, the card works.
- **Memories.** Some mornings it holds up a photo from this day, years ago.
- **The photo booth.** Open a photo and click the frog. Now it's pixel art.
- **Cleaning up.** Say *clean up my photos*. It finds doubles and blurry ones, and eats the ones you say yes to. They end up in the Trash.
- **Focus.** Say *focus 25*. It naps next to you while you work, and wakes you for a break.
- **Every app.** Tap the right ⌘ key anywhere and ask. Hold the right ⌥ key and talk, and it types what you say.
- **Tricks.** Say "watch me", show it something once, and it does it for you after that.
- **While you're away.** It makes cards and reminds you of things.

It asks before it sends, buys, deletes or changes anything. And it starts as a tadpole: it grows while you use it.

![Cards on the desk: a calendar, a game and a record player](docs/app-games.png)

![The frog shows you around the first time, in a pond at night](docs/app-setup.png)

## What you need

- A Mac with Apple silicon and macOS 15 or newer. There's no Windows version.
- For everything you ask besides photos and music: [Claude Code](https://claude.com/claude-code), with your own login. Phota starts the copy you installed yourself, and never sees your login.
- For clicking and typing in other apps: [Node](https://nodejs.org) 22 or newer.

## Opening it the first time

This frog isn't registered with Apple, so your Mac stops it the first time:

1. Unzip it, put Phota in your Applications folder and open it. Your Mac says it can't check the app. Click Done.
2. Open System Settings, then Privacy & Security, and scroll down.
3. Next to the line about Phota, click Open Anyway.

If you'd rather not do that, build it yourself.

After that it updates itself. When there's a new version, the frog comes with a parcel and asks if you want it. It only takes one that's signed with the same key as the Phota you have. (Version 0.1 couldn't do that yet, so download 0.2 yourself once.)

## Building it

```sh
git clone https://github.com/Nesbesss/phota.git
cd phota
./make-app.sh
```

You need Xcode (Phota is made with 27.1). The first time, this also fetches the models that look at your photos, about 200 MB.

## What leaves your Mac, and what doesn't

Your photos are looked at by a small model on your Mac. They aren't uploaded, and there's no account.

These do go out:

| When | What | Where |
| --- | --- | --- |
| You ask the frog something | Your question, and what it needs to read to answer it | Claude, through your own Claude Code |
| You said yes to the frog getting to know you | What it reads in your files to write its notebook | Claude, through your own Claude Code |
| You look up a song | The words you typed, or the title and artist | iTunes, ListenBrainz, Wikidata, Spotify, LRCLIB (lyrics) |
| Once a day | "What's the newest version?" You can switch this off in the settings | GitHub |
| You keep a live card | A city, a currency or a coin | Open-Meteo, Frankfurter, CoinGecko |

Your calendar only goes to Claude when you ask the frog about your plans. The card with your day never leaves your Mac.

A game from someone else runs in a closed box: no files, no internet, no other programs ([`Arcade.swift`](Phota/Games/Arcade.swift)). And before you keep a card from someone else, you see where it looks and what its buttons do.

You can read the frog's notebook, erase it, or tell it to stop. It keeps away from places like your password manager, browser profiles and address book, and filters out what looks like a key or password ([`Manners.swift`](Phota/Agent/Manners.swift)).

## Finding your way in the code

The app is Swift, drawn with Metal, without packages from others.

| Folder | What's in it |
| --- | --- |
| `Phota/Frog` | The frog. [`frog.svg`](Phota/Frog/frog.svg) is the drawing: change it, build again, and the frog changes |
| `Phota/Brain` | Looking at photos and understanding questions, on your Mac |
| `Phota/Stage` | Everything on the screen |
| `Phota/Cards` | The cards, and how the frog makes them |
| `Phota/Games` | The games, and the box they run in. [`snake.js`](Phota/Games/snake.js) is a good one to start with |
| `Phota/Update` | How it updates itself |
| `Phota/Agent` | Talking to Claude Code, the notebook, and what the frog may do |
| `Phota/Visit` | The frog in other apps |
| `Hands` | Clicking and typing, with [nassimdive](https://github.com/Nesbesss/nassimdive) |
| `docs` | The website. The same frog, in plain JavaScript |

The lyrics and the live cards were built by the frog itself. Someone asked.

![Cards the frog can make](docs/app-cards.png)

## Thanks

- [SigLIP 2](https://huggingface.co/google/siglip2-base-patch32-256) by Google looks at the photos (Apache 2.0)
- [Pixelify Sans](https://github.com/eifetx/Pixelify-Sans) is the lettering (SIL Open Font License)

Phota is a hobby project. It isn't made or endorsed by Anthropic, Apple, Google or Spotify.

[MIT licence](LICENSE)
