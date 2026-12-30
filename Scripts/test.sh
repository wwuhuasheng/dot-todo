#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -parse-as-library Sources/DotTodo/{Candidate,CloudRecognition}.swift Tests/CloudChecks.swift -o build/cloud-check
build/cloud-check
swiftc -parse-as-library Sources/DotTodo/{Candidate,CloudRecognition,AISettings,Theme}.swift Tests/SessionChecks.swift -o build/session-check
build/session-check
# Retain historical parser fixtures for comparison, outside the shipped app.
legacy=(Tests/Legacy/{ClockParser,ScheduleChange,Recruitment,Parser}.swift)
swiftc Sources/DotTodo/Candidate.swift "${legacy[@]}" Tests/main.swift -o build/check
build/check
swiftc -parse-as-library Sources/DotTodo/Candidate.swift "${legacy[@]}" Tests/MessageChecks.swift -o build/messages
build/messages
swiftc Sources/DotTodo/{Candidate,Save,Theme}.swift "${legacy[@]}" Tests/SaveChecks.swift -o build/save-check
build/save-check
swiftc -parse-as-library Sources/DotTodo/{Candidate,ScreenText,RegionCapture,Theme}.swift "${legacy[@]}" Tests/Legacy/LegacyScreenText.swift Tests/ImageChecks.swift -o build/image-check
build/image-check
swiftc -parse-as-library Sources/DotTodo/Shortcut.swift Tests/ShortcutChecks.swift -o build/shortcut-check
build/shortcut-check
if [ "${ENTRY_WINDOW_TESTS:-0}" = 1 ]; then
    swiftc -parse-as-library -D ENTRY_CHECKS Sources/DotTodo/*.swift Tests/EntryWindowChecks.swift -o build/entry-window-check
    build/entry-window-check
fi
# Only opt in on a Mac with an unlocked login keychain. Never use production credentials.
if [ "${KEYCHAIN_TESTS:-0}" = 1 ]; then
    swiftc -parse-as-library Sources/DotTodo/{Candidate,CloudRecognition,AISettings,Theme}.swift Tests/RememberChecks.swift -o build/remember-test
    build/remember-test write
    build/remember-test read
    build/remember-test clear
fi
