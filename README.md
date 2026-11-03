# Loop Chat

Loop Chat is a modern Flutter-based messaging application designed with a responsive Material 3 interface and an offline-first local chat experience.

## Overview

This repository contains the full source code for a chat app that focuses on:

- local message storage
- responsive desktop and mobile layouts
- WhatsApp-style onboarding flow
- theme customization
- simple in-app chat interactions

The application code is organized inside the `loop_chat/` directory.

## Project Structure

```text
Loop-Chat/
├── .idea/
├── loop_chat/
│   ├── android/
│   ├── assets/
│   ├── docs/
│   ├── ios/
│   ├── lib/
│   ├── linux/
│   ├── macos/
│   ├── test/
│   ├── web/
│   ├── windows/
│   ├── .gitignore
│   ├── .metadata
│   ├── analysis_options.yaml
│   ├── README.md
│   ├── pubspec.lock
│   └── pubspec.yaml
├── .gitignore
└── README.md
```

## Features

- offline-first chat experience
- responsive design for mobile, tablet, and desktop
- WhatsApp-style phone number and OTP onboarding
- Material 3 styling with multiple accent themes
- local persistence using shared preferences
- conversation search and message actions
- simulated replies and interactive chat behavior

## Getting Started

### Prerequisites

- Flutter SDK 3.35.7 or newer
- Dart SDK 3.9.2 or newer

### Installation

```bash
cd loop_chat
flutter pub get
```

### Run the App

```bash
flutter run
```

### Optional platform targets

```bash
flutter run -d chrome
flutter run -d linux
flutter build apk --release
```

## Notes

The detailed app documentation and project-specific instructions are already included in:

- `loop_chat/README.md`

This repository root README provides a quick project overview and entry point for the Flutter application.
