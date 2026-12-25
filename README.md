# Jarvis Assistant

A cross-platform personal assistant for Android, iOS, Windows, macOS, Linux and the web.

## Features

- Voice input and spoken replies
- Offline command engine (no internet required for built-in commands)
- Morning briefing for weather-free status, reminders and system-ready prompts
- Personal reminders stored locally on the device
- Text assistant and conversation history
- Open calls, SMS, maps and web destinations
- Device-safe action confirmation before external actions
- GitHub Actions builds for Android, web, Windows and Linux

> Real incoming calls and full control of a phone or PC require platform permissions and, for automatic phone calls, a trusted server or native automation integration.

## Download

GitHub Actions creates release artifacts after every push to `main`.

1. Open **Actions** in this repository.
2. Select **Build Jarvis releases**.
3. Open the newest successful run.
4. Download `jarvis-android`, `jarvis-web`, `jarvis-windows` or `jarvis-linux`.

## Build locally

```bash
flutter pub get
flutter run
flutter build apk
flutter build web
flutter build windows
flutter build linux
```
