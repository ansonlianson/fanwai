<p align="center">
  <img src=".github/assets/banner.jpg" alt="Fanwai: every song has a story" width="100%">
</p>

<p align="center">
  <a href="https://fanwai.xyz/#waitlist"><img src="https://img.shields.io/badge/TestFlight-apply-dbcca6?style=flat-square&labelColor=231c14&logo=apple&logoColor=edebe3" alt="TestFlight"></a>
  <img src="https://img.shields.io/badge/iOS-27%2B-dbcca6?style=flat-square&labelColor=231c14&logo=apple&logoColor=edebe3" alt="iOS 27+">
  <img src="https://img.shields.io/badge/Swift-6-dbcca6?style=flat-square&labelColor=231c14&logo=swift&logoColor=edebe3" alt="Swift 6">
  <a href="CHANGELOG.md"><img src="https://img.shields.io/badge/version-0.5.70%20%2899%29-dbcca6?style=flat-square&labelColor=231c14" alt="0.5.70 (99)"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-dbcca6?style=flat-square&labelColor=231c14" alt="license Apache-2.0"></a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <b>English</b> · <a href="https://fanwai.xyz">Website</a> · <a href="CHANGELOG.md">Changelog (Chinese)</a> · <a href="https://fanwai.xyz/privacy">Privacy (Chinese)</a>
</p>

Fanwai (番外, "the story outside the main one") is an iPhone app. Play a song and it looks up where the song came from, and the films, anime, games, originals and covers connected to it. Every story carries its source, one tap away. It works with Apple Music, QQ Music and NetEase Cloud Music. The interface is in Chinese.

<p align="center">
  <img src=".github/assets/screens.jpg" alt="The Now, Record Wall, Clues and Lookup Service screens" width="100%">
</p>

<p align="center"><sub>Left to right: Now, Record Wall, Clues, Lookup Service.</sub></p>

## Install

Fanwai is in a TestFlight beta. [Apply on fanwai.xyz](https://fanwai.xyz/#waitlist) with a name and an e-mail address; once approved, the TestFlight invitation goes to that address.

Requires an iPhone with iOS 27. You can also [build it from source](#build-from-source) and use your own DeepSeek or OpenAI key.

## What’s new in 0.5.70

- **Song recognition.** Tap the button at the top right of Now, in Control Center or on the Action button to identify a song playing nearby; once it is recognised, its story is looked up.
- **Work pages look like Now.** Films, series, games and books stand on the same shelf; Douban and Wikipedia sit beside the title, and Douban opens in its app when installed.
- **Names in stories open**: who they are and what the story says about them.
- **Story text follows the system text size**, and the vinyl has a new material.

Everything else is in the [changelog (Chinese)](CHANGELOG.md).

## How it works

Fanwai first asks public databases (Wikidata, MusicBrainz, Wikipedia) and keeps what they can confirm. The rest goes to a large language model with web search, in one of two ways:

| Lookup service | How it searches |
| --- | --- |
| Fanwai (default in the official TestFlight build) | Requests go through Fanwai’s relay (`Server/relay`), which uses the author’s DeepSeek account. The author pays. |
| DeepSeek (your key) | Fanwai has the model write search queries, finds and reads pages with DeepSeek’s search API, then has the model write from those pages. |
| OpenAI or another service (your key) | The model uses the web search built into the Responses API, searching and writing on its own; Fanwai records the pages it read. |

Fanwai checks every relation and story against the source it cites and hides what doesn’t match. Covers and posters come from the public iTunes catalog, Douban and Wikimedia.

There are no accounts and no ads. Your collection and history stay on the phone. With your own key, the key lives in the iOS keychain and lookups go straight from the phone to the service you chose, not through Fanwai’s server.

## Build from source

You need macOS, Xcode with the iOS 27 SDK, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
xcodegen generate     # creates Pianwai.xcodeproj
Tools/test.sh         # builds and runs the unit tests on an iPhone simulator
```

The simulator opens on a bundled sample song and needs no key. To look up real songs, add your own DeepSeek or OpenAI key in Settings › 查歌服务.

Fanwai’s free lookup service only accepts the official TestFlight install: the server uses Apple App Attest to check that a request comes from the app signed by the author, so a build from source can’t use it. To run on a device, set your own team, bundle identifiers for the app and the widget, and the App Group both targets share.

In this public repository, album covers, film posters and portraits used by the bundled samples are grey placeholders (they belong to their owners); the app package has the originals. Tests that read internal evaluation material or archived web articles are not published.

## Contributing

Issues and pull requests are welcome: bug fixes, interface and motion work, features, ideas. For anything large, open an issue first so we can agree on the direction. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Versions

Each public version is a source snapshot of the TestFlight build with the same number, tagged `v<version>-<build>`. Current version: 0.5.70 (99).

## Feedback

- Problems and requests: open an [issue](https://github.com/ansonlianson/fanwai/issues).
- TestFlight testers can also use 更多 › 反馈结果 on the Now screen, or Send Beta Feedback in TestFlight.
- Security problems: report privately via [Security › Report a vulnerability](https://github.com/ansonlianson/fanwai/security/advisories/new).

## License

The source code is licensed under the [Apache License 2.0](LICENSE): use it, change it, redistribute it, including commercially. The name 番外 / Fanwai and the app icon are not part of the license; if you ship your own app from this code, give it another name and icon. See [NOTICE](NOTICE).

---

<sub>© 2026 anson · Apple Music, QQ Music, NetEase Cloud Music, DeepSeek, OpenAI and other names and icons belong to their owners.</sub>
