# Fenir for phones

The phone app for [Fenir](https://github.com/kaishi00/Fenir), a self-hosted
assistant that one person installs and a whole household uses.

**Status: a test of how it feels.** Home, a chat for each bot, holding to talk
and the first page of Settings are here, with made-up content. Nothing talks to
a server, and nothing is recorded. Fenir's server and web app are in
[the main repository](https://github.com/kaishi00/Fenir), and this app will use
the same public API.

It is a native iPhone app, in Swift, for iOS 18 and later.

## Building it

On a Mac with Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`):

    xcodegen generate
    open Fenir.xcodeproj

## Where things are

- `Fenir/App` holds the pages and the swipes between them. `Fenir/Dock` is the
  one thing at the bottom, `Fenir/Chat` a bot's place.
- `Fenir/Model` is what the screens read. It knows nothing about where the
  content comes from.
- `Fenir/MadeUp` is an example household in place of a server.

CI films the app while its tests use it. The film and the pictures are in the
run's artifact `shown`.

The fonts are Red Hat's, under the [SIL Open Font License](Fenir/Fonts/OFL.txt).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). To report a security problem, see
[SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE)
