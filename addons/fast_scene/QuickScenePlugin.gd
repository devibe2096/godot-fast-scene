@tool
extends "ExtendedEditorPlugin.gd"
## Quick Scene Runner全体とGodot上部の実行ボタンを管理する。
## QuickSceneDockを生成し、選択されたシーンの保存・表示・ショートカット実行を仲介する。

enum ShowQuickRunLabelSetting {
	HIDDEN,
	FILENAME_ONLY,
	FULL_PATH
}

const SHORTCUT_PATH = "quick_scenes/play_quick_scene"

const SCENE_LIST_SETTING = "addons/quick_scenes/scene_list_file"
const QUICK_RUN_LABEL_SETTING = "addons/quick_scenes/show_quick_run_label"
const MAX_QUICK_RUN_WIDTH_SETTING = "addons/quick_scenes/max_quick_run_label_width"

const LEGACY_SCENE_LIST = "addons/quick_scenes/scene_list"

var scenes_path: String
var label_state: ShowQuickRunLabelSetting
var label_width: float
var thumbnail_directory := "res://.godot/quick_scene_runner/thumbnails"

var dock: EditorDock
var quick_run_shortcut: Shortcut

func _init() -> void:
	add_plugin_translations_from_directory("res://addons/fast_scene/Translations")

func _enter_tree():
	var scene_data: Array
	var stack_names := PackedStringArray()
	var stack_count := -1
	
	scenes_path = define_project_setting(SCENE_LIST_SETTING, "res://quick_scenes.txt", PROPERTY_HINT_SAVE_FILE)
	track_project_setting(SCENE_LIST_SETTING)
	
	# Compat
	if ProjectSettings.has_setting(LEGACY_SCENE_LIST):
		var scene_list: PackedStringArray = ProjectSettings.get_setting(LEGACY_SCENE_LIST)
		ProjectSettings.set(LEGACY_SCENE_LIST, null)
		
		for scene in scene_list:
			scene_data.append({path = scene, style = {}})
		
		save_scenes(scene_data)
	else:
		var scene_file := FileAccess.open(scenes_path, FileAccess.READ)
		if scene_file:
			var data_string := scene_file.get_as_text()
			var data_variant = str_to_var(data_string)
			if data_variant == null: # Compat
				var scene_list := data_string.split("\n")
				for scene in scene_list:
					# 空ファイル・末尾改行で空パスの項目が作られないようにする。
					if scene.strip_edges().is_empty():
						continue
					scene_data.append({"path": scene.strip_edges(), "style": {}})
				scene_file.close()
				save_scenes(scene_data)
			elif data_variant is Dictionary:
				var saved_data: Dictionary = data_variant
				var saved_scenes: Variant = saved_data.get("scenes", [])
				if saved_scenes is Array:
					scene_data = saved_scenes
				var saved_names: Variant = saved_data.get("stack_names", PackedStringArray())
				if saved_names is PackedStringArray:
					stack_names = saved_names
				elif saved_names is Array:
					stack_names = PackedStringArray(saved_names)
				stack_count = int(saved_data.get("stack_count", -1))
			elif data_variant is Array:
				scene_data = data_variant
	label_state = define_editor_setting(QUICK_RUN_LABEL_SETTING, ShowQuickRunLabelSetting.HIDDEN, PROPERTY_HINT_ENUM, "Hidden,Filename Only,Full Path (if Possible)")
	track_editor_setting(QUICK_RUN_LABEL_SETTING)
	label_width = define_editor_setting(MAX_QUICK_RUN_WIDTH_SETTING, 200.0)
	track_editor_setting(MAX_QUICK_RUN_WIDTH_SETTING)
	quick_run_shortcut = register_editor_shortcut(SHORTCUT_PATH, tr_extract.tr("Run Fast Scene"), KEY_F9)
	quick_run_shortcut.resource_name = tr_extract.tr("Run Fast Scene")
	set_process_shortcut_input(true)
	dock = preload(
		"res://addons/fast_scene/QuickSceneDock.tscn"
	).instantiate()
	dock.plugin = self
	dock.thumbnail_directory = thumbnail_directory
	dock.scene_list = scene_data
	dock.saved_stack_names = stack_names
	dock.saved_stack_count = stack_count
	add_dock(dock)

func _shortcut_input(event: InputEvent) -> void:
	if quick_run_shortcut and quick_run_shortcut.matches_event(event) and is_instance_valid(dock):
		if dock.get_selected_scene() >= 0:
			dock.run_scene()
			get_viewport().set_input_as_handled()

func _exit_tree():
	# 遅延保存の待機中にプラグインが無効化されても、変更を失わないよう保存しておく。
	if is_instance_valid(dock) and dock.scene_list_dirty:
		dock.save_scenes()
	remove_dock(dock)
	dock.queue_free()
	quick_run_shortcut = null

func update_play_button():
	if is_instance_valid(dock):
		dock.update_run_fast_scene_button()

func save_scenes(scenes: Array, stack_names := PackedStringArray(), stack_count := -1):
	_ensure_base_dir(scenes_path)
	var file := FileAccess.open(scenes_path, FileAccess.WRITE)
	if not file:
		EditorInterface.get_editor_toaster().push_toast(tr("Fast Scene: Could not save scene list."), EditorToaster.SEVERITY_ERROR)
		return
	file.store_string(var_to_str({
		"scenes": scenes,
		"stack_names": stack_names,
		"stack_count": stack_count,
	}))
	file.flush()

## ファイルの置き先フォルダが無ければ作る。
func _ensure_base_dir(file_path: String) -> void:
	var base_dir := file_path.get_base_dir()
	if not base_dir.is_empty() and not DirAccess.dir_exists_absolute(base_dir):
		DirAccess.make_dir_recursive_absolute(base_dir)

func _on_setting_changed(setting: String):
	if setting == QUICK_RUN_LABEL_SETTING or setting == MAX_QUICK_RUN_WIDTH_SETTING:
		var es := EditorInterface.get_editor_settings()
		label_state = es.get_setting(QUICK_RUN_LABEL_SETTING)
		label_width = es.get_setting(MAX_QUICK_RUN_WIDTH_SETTING)
		update_play_button()
	elif setting == SCENE_LIST_SETTING:
		var new_path := str(ProjectSettings.get_setting(SCENE_LIST_SETTING)).strip_edges()
		if new_path.is_empty():
			return
		_ensure_base_dir(new_path)
		if FileAccess.file_exists(scenes_path) and not FileAccess.file_exists(new_path):
			DirAccess.rename_absolute(scenes_path, new_path)
			EditorInterface.get_resource_filesystem().update_file(scenes_path)
			EditorInterface.get_resource_filesystem().update_file(new_path)
		
		scenes_path = new_path
