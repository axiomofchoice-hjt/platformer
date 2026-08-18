GODOT := godot
PROJECT := .
FRAMES := 180

# user:// 重定向到项目内（无头/沙箱环境下 ~/.local/share 可能不可写导致崩溃）
export XDG_DATA_HOME ?= $(CURDIR)/build/.godot-user

.PHONY: import test run run-frames export-win export-debug-win

import:
	$(GODOT) --headless --import --path $(PROJECT)

test:
	$(GODOT) --headless -s addons/gut/gut_cmdln.gd --path $(PROJECT) -gdir=res://test -ginclude_subdirs -gexit

run:
	$(GODOT) --headless --path $(PROJECT)

run-frames:
	$(GODOT) --headless --path $(PROJECT) --quit-after $(FRAMES)

export-win:
	$(GODOT) --headless --path $(PROJECT) --export-release "Windows Desktop" build/white_chamber.exe

export-debug-win:
	$(GODOT) --headless --path $(PROJECT) --export-debug "Windows Desktop" build/white_chamber.exe
