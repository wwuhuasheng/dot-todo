#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
swiftc Sources/DotTodo/{Candidate,ClockParser,ScheduleChange,Recruitment,Parser}.swift Tests/main.swift -o build/check
build/check
swiftc -parse-as-library Sources/DotTodo/{Candidate,ClockParser,ScheduleChange,Recruitment,Parser}.swift Tests/MessageChecks.swift -o build/messages
build/messages
swiftc Sources/DotTodo/{Candidate,ClockParser,ScheduleChange,Recruitment,Parser,Save,Theme}.swift Tests/SaveChecks.swift -o build/save-check
build/save-check
swiftc -parse-as-library Sources/DotTodo/{Candidate,ClockParser,ScheduleChange,Recruitment,Parser,ScreenText,RegionCapture,Theme}.swift Tests/ImageChecks.swift -o build/image-check
build/image-check
swiftc -parse-as-library Sources/DotTodo/Shortcut.swift Tests/ShortcutChecks.swift -o build/shortcut-check
build/shortcut-check
if [ "${ENTRY_WINDOW_TESTS:-0}" = 1 ]; then
    swiftc -parse-as-library -D ENTRY_CHECKS Sources/DotTodo/*.swift Tests/EntryWindowChecks.swift -o build/entry-window-check
    build/entry-window-check
fi
