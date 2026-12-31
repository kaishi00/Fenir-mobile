# Fenir for phones

The phone app for [Fenir](https://github.com/kaishi00/Fenir), a self-hosted
assistant that one person installs and a whole household uses.

**Status: being designed.** What is here starts and shows its name, nothing
more. Fenir's server and web app are in
[the main repository](https://github.com/kaishi00/Fenir), and this app will use
the same public API.

It is a native iPhone app, in Swift and SwiftUI, for iOS 18 and later.

## Building it

On a Mac with Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen)
(`brew install xcodegen`):

    xcodegen generate
    open Fenir.xcodeproj

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). To report a security problem, see
[SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE)
