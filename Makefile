GODOT := godot
PROJECT := .
FRAMES := 180

# user:// 重定向到项目内（无头/沙箱环境下 ~/.local/share 可能不可写导致崩溃）
USER_DATA_HOME := $(CURDIR)/build/.godot-user
export XDG_DATA_HOME ?= $(USER_DATA_HOME)

# 导出模板只装在真实的 XDG 数据目录，而导出器只在 XDG_DATA_HOME 下查找模板。
# 因此把模板目录软链进项目内的 user:// 目录（只需读权限，不要求 HOME 可写）。
# 链接位置固定在项目内，即使外部覆盖了 XDG_DATA_HOME 也不会动到真实模板。
REAL_DATA_HOME := $(HOME)/.local/share
TEMPLATES_LINK := $(USER_DATA_HOME)/godot/export_templates

.PHONY: import test test-realtime run run-frames export-win export-debug-win link-templates

# 幂等：把真实导出模板链接到 user:// 目录下（导出目标的前置步骤）
link-templates:
	@mkdir -p "$(dir $(TEMPLATES_LINK))"
	@if [ -L "$(TEMPLATES_LINK)" ] && [ -e "$(TEMPLATES_LINK)" ]; then exit 0; fi; \
	rmdir "$(TEMPLATES_LINK)" 2>/dev/null || true; \
	ln -sfn "$(REAL_DATA_HOME)/godot/export_templates" "$(TEMPLATES_LINK)"; \
	echo "link-templates: $(TEMPLATES_LINK) -> $(REAL_DATA_HOME)/godot/export_templates"

import:
	$(GODOT) --headless --import --path $(PROJECT)

# --fixed-fps 60：物理仍按 60Hz 模拟，但主循环**不再按墙钟等**——GUT 的
# wait_physics_frames(60) 会尽快跑完 60 个物理步。全量 195 用例 209.7s → 4.8s。
# 测试里没有墙钟依赖（grep Time./OS. 只有截图路径）；将来若出现依赖真实时间的
# 用例，用 test-realtime 跑旧行为。
test:
	$(GODOT) --headless --fixed-fps 60 -s addons/gut/gut_cmdln.gd --path $(PROJECT) -gdir=res://test -ginclude_subdirs -gexit

# 旧的实时跑法（每个 wait_physics_frames 都按 60Hz 墙钟等），只在排查
# "固定步长下才出现"的时序问题时用；正常跑 make test。
test-realtime:
	$(GODOT) --headless -s addons/gut/gut_cmdln.gd --path $(PROJECT) -gdir=res://test -ginclude_subdirs -gexit

run:
	$(GODOT) --headless --path $(PROJECT)

run-frames:
	$(GODOT) --headless --path $(PROJECT) --quit-after $(FRAMES)

export-win: link-templates
	$(GODOT) --headless --path $(PROJECT) --export-release "Windows Desktop" build/platformer.exe

export-debug-win: link-templates
	$(GODOT) --headless --path $(PROJECT) --export-debug "Windows Desktop" build/platformer.exe
