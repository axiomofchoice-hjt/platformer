GODOT := godot
PROJECT := .
FRAMES := 180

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
	$(GODOT) --headless --path $(PROJECT) --export-release "Windows Desktop" build/wsl_godot_demo.exe

export-debug-win:
	$(GODOT) --headless --path $(PROJECT) --export-debug "Windows Desktop" build/wsl_godot_demo.exe
