# Trackpad Gestures

This is a menu-bar macOS app that maps trackpad gestures to actions.

Current built-in mappings:

- Two-finger horizontal swipe → volume up/down.
- One-finger swipe beginning at the right edge → brightness slider.
- One-finger swipe beginning at the left edge → brightness slider.

Choose **Edit Gesture Configurations…** from the menu-bar icon to enable, disable, add, or change mappings. Configurations are saved in `UserDefaults`.

## Build and run

Run `./build_app.sh` on macOS. The app uses Apple’s private `MultitouchSupport` framework, so macOS may require the app to be allowed under **System Settings → Privacy & Security → Input Monitoring**. A development self-signed app may also need to be allowed in **Accessibility** depending on the macOS version.

For development, use a stable code-signing identity so macOS does not forget Accessibility permission after every rebuild. Create a Code Signing certificate in Keychain Access, find its name with `security find-identity -v -p codesigning`, then build with:

```sh
CODESIGN_IDENTITY="Your Code Signing Certificate Name" ./build_app.sh
```

Ad-hoc signing is used when `CODESIGN_IDENTITY` is omitted, but macOS can request permission again whenever the binary changes.

The framework and touch structure are private APIs. They are suitable for a personal utility, but a distributable App Store-quality product should replace this input layer with a supported driver/input approach where possible.
