@tool
extends EditorDock
## Quick Scene Runnerのドック全体と、最大30個のシーン分類タブを管理する。
## QuickScenePluginから生成され、各シーン項目の追加・保存・実行・編集・並べ替えを仲介する。

@onready var add_scene_button: Button = %AddSceneButton
@onready var add_current_scene_button: Button = %AddCurrentSceneButton
# 分類のデータ（件数・名前・選択中）は非表示のTabBarが持ち、表示と操作はプルダウンが担う。
# 既存の保存形式や分類番号の扱いをTabBar基準のまま変えずに見た目だけ差し替えるため。
@onready var scene_stack_tabs: TabBar = %SceneStackTabs
@onready var scene_stack_dropdown: Button = %SceneStackDropdown
# タブ一覧のポップアップ。PopupMenuは項目の一部だけをスクロール外に固定できないため、
# 操作ボタン行（固定）＋タブ一覧（スクロール）を自前のPopupPanelで組む。
var stack_popup: PopupPanel
var stack_list: VBoxContainer
var stack_scroll: ScrollContainer
var stack_new_button: Button
var stack_rename_button: Button
var stack_delete_button: Button
@onready var stop_project_button: Button = %StopProjectButton
@onready var run_fast_scene_button: Button = %RunFastSceneButton
@onready var run_current_scene_button: Button = %RunCurrentSceneButton
@onready var stack_context_menu: PopupMenu = %StackContextMenu
@onready var rename_stack_dialog: ConfirmationDialog = %RenameStackDialog
@onready var rename_stack_edit: LineEdit = %RenameStackEdit
@onready var scenes_container: HFlowContainer = %Scenes
@onready var save_timer: Timer = %SaveTimer
@onready var style_dialog: AcceptDialog = $StyleDialog
var drop_preview: Panel
var drop_style: StyleBoxFlat

var plugin: EditorPlugin
var scene_list_dirty: bool

var scene_list: Array
var saved_stack_names := PackedStringArray()
var saved_stack_count := -1
var selected_scene := -1
var context_stack := -1
## 各項目の上段（パス欄とアイコン）の並び順。全項目共通で、端末ごとのプロジェクトメタデータに保存する。
var icon_order := PackedStringArray()
## タブのプルダウンへドロップした項目の移動先を選ぶメニューと、その対象項目。
var move_stack_menu: PopupMenu
var move_stack_scene: Control
# トラックパッドのスクロール量の蓄積。1回のなぞりで何タブも飛ばないよう、しきい値ごとに1つ送る。
var _stack_pan_accumulated := 0.0
## トラックパッドでタブを1つ送るのに必要なスクロール量（PanGestureのdelta.y累計）。
const STACK_PAN_STEP := 1.5

const DEFAULT_STACK_COUNT := 2
const MAX_STACK_COUNT := 30
## タブ一覧（操作ボタン行を除く）の高さ(px、エディター倍率適用前)。件数に関わらずこの高さで固定し、最初からスクロールさせる。
const DROPDOWN_MAX_HEIGHT := 220
const STOP_ICON_COLOR := Color("ff5a5f")
const FAST_SCENE_ICON_COLOR := Color("ffffff")
const THUMBNAIL_MAX_SIZE := 256

var thumbnail_directory := "res://.godot/quick_scene_runner/thumbnails"

func _ready() -> void:
	if is_part_of_edited_scene():
		return
	
	plugin.scene_changed.connect(_on_scene_changed)
	EditorInterface.get_resource_filesystem().filesystem_changed.connect(_on_filesystem_changed)
	_restore_stack_tabs()
	# タブ構成はシーン一覧と同じプロジェクトファイルへ保存し、別OSでも共有する。
	# 旧版の端末ローカル設定を読み込んだ場合も、この時点で共有形式へ移行する。
	save_scenes()
	
	selected_scene = EditorInterface.get_editor_settings().get_project_metadata("quick_scenes", "selected_scene", -1)
	scene_stack_tabs.current_tab = clampi(
		EditorInterface.get_editor_settings().get_project_metadata("quick_scenes", "selected_stack", 0),
		0,
		scene_stack_tabs.tab_count - 1
	)
	icon_order = _sanitize_icon_order(
		EditorInterface.get_editor_settings().get_project_metadata("quick_scenes", "icon_order", PackedStringArray())
	)

	for data in scene_list:
		add_scene(data, false)

	_update_visible_stack()
	
	select_button()
	
	scenes_container.set_drag_forwarding(Callable(), _scene_can_drop, _scene_drop)
	# 項目をタブのプルダウンへドロップすると、移動先タブをポップアップで選ばせる。
	scene_stack_dropdown.set_drag_forwarding(Callable(), _dropdown_can_drop, _dropdown_drop)
	move_stack_menu = PopupMenu.new()
	add_child(move_stack_menu)
	move_stack_menu.id_pressed.connect(_on_move_stack_menu_id_pressed)
	_build_stack_popup()
	_sync_stack_dropdown()
	scene_stack_dropdown.icon = _make_updown_icon(get_theme_color(&"font_color", &"Button"))

func _process(_delta: float) -> void:
	if is_part_of_edited_scene() or not is_node_ready():
		return
	_update_stop_project_button(EditorInterface.is_playing_scene())

func _notification(what: int) -> void:
	if is_part_of_edited_scene():
		return
	
	match what:
		NOTIFICATION_ENTER_TREE:
			if drop_preview:
				return
			
			drop_preview = %DropPreview
			drop_preview.owner = null
			drop_preview.get_parent().remove_child(drop_preview)
			drop_style = drop_preview.get_theme_stylebox(&"panel")
		
		NOTIFICATION_THEME_CHANGED:
			if not is_node_ready():
				await ready
			
			add_scene_button.icon = get_theme_icon(&"Add", &"EditorIcons")
			add_current_scene_button.icon = get_theme_icon(&"Add", &"EditorIcons")
			stop_project_button.icon = get_theme_icon(&"Stop", &"EditorIcons")
			run_fast_scene_button.icon = get_theme_icon(&"TransitionSync", &"EditorIcons")
			run_current_scene_button.icon = get_theme_icon(&"PlayScene", &"EditorIcons")
			scene_stack_dropdown.icon = _make_updown_icon(get_theme_color(&"font_color", &"Button"))
			if stack_new_button:
				stack_new_button.icon = get_theme_icon(&"Add", &"EditorIcons")
				stack_rename_button.icon = get_theme_icon(&"Rename", &"EditorIcons")
				stack_delete_button.icon = get_theme_icon(&"Remove", &"EditorIcons")
			_apply_icon_color(stop_project_button, STOP_ICON_COLOR)
			_apply_icon_color(run_fast_scene_button, FAST_SCENE_ICON_COLOR)
			
			var accent_color := get_theme_color(&"accent_color", &"Editor")
			drop_style.border_color = accent_color
			drop_style.bg_color = Color(accent_color, 0.25)
		
		NOTIFICATION_DRAG_BEGIN:
			var data = get_viewport().gui_get_drag_data()
			if data.get("type", "") == "quick_scene":
				drop_preview.custom_minimum_size = scenes_container.get_child(0).size
				for scene: Control in scenes_container.get_children():
					scene.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
		
		NOTIFICATION_DRAG_END:
			if drop_preview.get_parent():
				drop_preview.get_parent().remove_child(drop_preview)
			
			for scene: Control in scenes_container.get_children():
				scene.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_INHERITED
		
		NOTIFICATION_PREDELETE:
			if drop_preview:
				drop_preview.queue_free()

func add_scene_with_path(scene_path: String, style: Dictionary = {}):
	add_scene({path = scene_path, style = style, stack = scene_stack_tabs.current_tab})

func add_scene(data: Dictionary, ur := true):
	var scene: Control = preload("uid://b6qyveu25w7m5").instantiate()
	scenes_container.add_child(scene)
	scene.setup(self, data)
	scene.stack_id = clampi(scene.stack_id, 0, scene_stack_tabs.tab_count - 1)
	scene.visible = scene.stack_id == scene_stack_tabs.current_tab
	scene.request_save.connect(save_scenes_delayed)
	scene.request_edit.connect(edit_scene_style.bind(scene))
	scene.current_changed.connect(plugin.update_play_button)
	
	if not ur:
		return
	
	save_scenes_with_dirty()
	
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(tr("Add Fast Scene"), UndoRedo.MERGE_DISABLE, null, false, false)
	undo_redo.add_do_method(scenes_container, &"add_child", scene)
	undo_redo.add_do_method(self, &"save_scenes_with_dirty")
	undo_redo.add_do_reference(scene)
	undo_redo.add_undo_method(scenes_container, &"remove_child", scene)
	undo_redo.add_undo_method(self, &"save_scenes_with_dirty")
	undo_redo.commit_action(false)

func set_scene_path(scene: Control, path: String):
	if path == scene.scene_path:
		return
	
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(tr("Assign Fast Scene"), UndoRedo.MERGE_DISABLE, null, false, false)
	undo_redo.add_do_method(scene, &"set_scene_path", path)
	undo_redo.add_do_method(self, &"save_scenes_with_dirty")
	undo_redo.add_undo_method(scene, &"set_scene_path", scene.scene_path)
	undo_redo.add_undo_method(self, &"save_scenes_with_dirty")
	undo_redo.commit_action()

## 保存値から未知の名前を除き、足りない要素（後から追加したアイコン等）を既定位置の順で補う。
func _sanitize_icon_order(saved: PackedStringArray) -> PackedStringArray:
	var defaults: PackedStringArray = preload("uid://ds1qnf3ewq0n5").ORDERABLE_NODES # QuickScene.gd
	var result := PackedStringArray()
	for node_name in saved:
		if node_name in defaults and not node_name in result:
			result.append(node_name)
	for i in defaults.size():
		if not defaults[i] in result:
			result.insert(mini(i, result.size()), defaults[i])
	return result

## draggedをtargetの前（after=falseなら）／後ろへ移し、全項目へ反映して保存する。
func move_icon(dragged: String, target: String, after: bool) -> void:
	var order := icon_order.duplicate()
	order.remove_at(order.find(dragged))
	var target_index := order.find(target)
	if target_index < 0:
		return
	order.insert(target_index + (1 if after else 0), dragged)
	icon_order = order
	EditorInterface.get_editor_settings().set_project_metadata("quick_scenes", "icon_order", icon_order)
	for scene: Control in _get_quick_scenes():
		scene.apply_icon_order(icon_order)

func _dropdown_can_drop(_pos: Vector2, data: Variant) -> bool:
	return data is Dictionary and data.get("type", "") == "quick_scene"

func _dropdown_drop(pos: Vector2, data: Variant) -> void:
	move_stack_scene = data["scene"]
	move_stack_menu.clear()
	for tab in scene_stack_tabs.tab_count:
		move_stack_menu.add_item(scene_stack_tabs.get_tab_title(tab), tab)
		# 今いるタブへは移動しても意味が無いので選べなくする。
		move_stack_menu.set_item_disabled(tab, tab == move_stack_scene.stack_id)
	move_stack_menu.reset_size()
	# 右クリックメニューと同じ座標系（ドロップ地点の画面座標）で出す。
	move_stack_menu.position = Vector2i(scene_stack_dropdown.get_screen_position() + pos)
	move_stack_menu.popup()

func _on_move_stack_menu_id_pressed(tab: int) -> void:
	var scene := move_stack_scene
	move_stack_scene = null
	if not is_instance_valid(scene) or tab == scene.stack_id:
		return
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(tr("Move Fast Scene To Tab"), UndoRedo.MERGE_DISABLE, null, false, false)
	undo_redo.add_do_method(self, &"_set_scene_stack", scene, tab)
	undo_redo.add_undo_method(self, &"_set_scene_stack", scene, scene.stack_id)
	undo_redo.commit_action()

func _set_scene_stack(scene: Control, tab: int) -> void:
	# 移動元タブのFast Scene指定を持ち込むと移動先で2つになるため外す（空になった側は正規化で補われる）。
	scene.bound.set_pressed_no_signal(false)
	scene.stack_id = tab
	_update_visible_stack()
	save_scenes_with_dirty()

func restore_stack_after_file_drop(stack: int) -> void:
	if stack < 0 or stack >= scene_stack_tabs.tab_count:
		return

	scene_stack_tabs.current_tab = stack
	_update_visible_stack()

func _apply_icon_color(button: Button, color: Color) -> void:
	button.add_theme_color_override(&"icon_normal_color", color)
	button.add_theme_color_override(&"icon_hover_color", color.lightened(0.12))
	button.add_theme_color_override(&"icon_pressed_color", color.darkened(0.12))
	button.add_theme_color_override(&"icon_focus_color", color)
	button.add_theme_color_override(&"icon_disabled_color", Color(color, 0.4))

func remove_scene(scene: Control):
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(tr("Remove Fast Scene"), UndoRedo.MERGE_DISABLE, null, false, false)
	undo_redo.add_do_method(self, &"do_remove_scene", scene)
	undo_redo.add_do_method(self, &"save_scenes_with_dirty")
	undo_redo.add_undo_method(scenes_container, &"add_child", scene)
	undo_redo.add_undo_method(scenes_container, &"move_child", scene, scene.get_index())
	undo_redo.add_undo_method(self, &"save_scenes_with_dirty")
	undo_redo.add_undo_reference(scene)
	undo_redo.commit_action()

func do_remove_scene(scene: Control):
	scene.bound.set_pressed_no_signal(false)
	scenes_container.remove_child(scene)
	_normalize_fast_scenes()
	plugin.update_play_button()

## Fast Sceneはタブごとに1つ。押した項目を同じタブ内で唯一の選択にする。
## ButtonGroupは全タブ共通の1択になってしまうため使わず、ここで排他を管理する。
func update_selected(scene: Control):
	for other: Control in _get_quick_scenes():
		if other != scene and other.stack_id == scene.stack_id:
			other.bound.set_pressed_no_signal(false)
	# 同じ項目をもう一度押しても選択解除させない（各タブに必ず1つ残す）。
	scene.bound.set_pressed_no_signal(true)
	save_scenes_with_dirty()

## 各タブのFast Sceneがちょうど1つになるよう整える。タブ削除で合流した・Undoで戻った等で
## 2つ以上になったら先頭だけ残し、0なら先頭のシーンを選ぶ。
func _normalize_fast_scenes() -> void:
	var has_fast := {}
	for scene: Control in _get_quick_scenes():
		if scene.bound.button_pressed:
			if has_fast.has(scene.stack_id):
				scene.bound.set_pressed_no_signal(false)
			else:
				has_fast[scene.stack_id] = true
	for scene: Control in _get_quick_scenes():
		if not has_fast.has(scene.stack_id):
			scene.bound.set_pressed_no_signal(true)
			has_fast[scene.stack_id] = true

func _get_quick_scenes() -> Array[Control]:
	var result: Array[Control] = []
	for child in scenes_container.get_children():
		if child != drop_preview:
			result.append(child)
	return result

func run_scene(scene: Control = null):
	if scene == null:
		var selected_index := get_selected_scene()
		if selected_index < 0:
			return
		scene = scenes_container.get_child(selected_index)
	
	var path := scene.get_resolved_scene_path() as String
	if FileAccess.file_exists(path):
		plugin.get_editor_interface().play_custom_scene(path)
	else:
		EditorInterface.get_editor_toaster().push_toast(tr("Fast Scene: Invalid scene to run."), EditorToaster.SEVERITY_ERROR)

func edit_scene(scene: Control):
	var path := scene.get_resolved_scene_path() as String
	if FileAccess.file_exists(path):
		plugin.get_editor_interface().open_scene_from_path(path)
	else:
		EditorInterface.get_editor_toaster().push_toast(tr("Fast Scene: Invalid scene to edit."), EditorToaster.SEVERITY_ERROR)

func update_scene_list():
	scene_list.clear()
	for scene in scenes_container.get_children():
		var scene_path: String = scene.get_stored_scene_path()
		
		
		scene_list.append({
			path = scene_path,
			style = scene.style,
			stack = scene.stack_id,
			fast = scene.bound.button_pressed,
		})

func save_scenes():
	plugin.save_scenes(get_scene_list(), _get_stack_names(), scene_stack_tabs.tab_count)

func save_scenes_with_dirty():
	_normalize_fast_scenes()
	plugin.update_play_button()
	scene_list_dirty = true
	save_scenes()

func save_scenes_delayed():
	scene_list_dirty = true
	save_timer.start()

func select_button():
	# 旧版（全タブ共通で1つ）の選択しか保存されていない場合は、その1つを所属タブのFast Sceneとして引き継ぐ。
	var has_saved_fast := scene_list.any(func(data: Dictionary) -> bool: return data.get("fast", false))
	if not has_saved_fast and selected_scene >= 0 and selected_scene < scenes_container.get_child_count():
		scenes_container.get_child(selected_scene).bound.set_pressed_no_signal(true)
	_normalize_fast_scenes()
	plugin.update_play_button()

func get_scene_list() -> Array:
	if scene_list_dirty:
		update_scene_list()
		scene_list_dirty = false
	
	return scene_list

## 表示中のタブで選択されているFast Sceneの添字（無ければ-1）。
func get_selected_scene() -> int:
	for quick_scene: Control in _get_quick_scenes():
		if quick_scene.stack_id == scene_stack_tabs.current_tab and quick_scene.bound.button_pressed:
			return quick_scene.get_index()
	return -1

func edit_scene_style(scene):
	style_dialog.show_dialog(scene)

func _on_add_scene_button_pressed():
	add_scene_with_path("")

func _on_add_current_scene_button_pressed():
	if not get_tree().edited_scene_root:
		return

	# 押下イベントの描画が落ち着いてから、現在表示中の2D/3D編集画面を読み戻す。
	await RenderingServer.frame_post_draw
	var scene_path := get_tree().edited_scene_root.scene_file_path
	var style := {}
	var thumbnail_path := _save_current_scene_thumbnail(scene_path)
	if not thumbnail_path.is_empty():
		style["thumbnail"] = thumbnail_path
	add_scene_with_path(scene_path, style)

func _save_current_scene_thumbnail(scene_path: String) -> String:
	var image := _capture_current_scene_image()
	if image == null or image.is_empty():
		EditorInterface.get_editor_toaster().push_toast(
			tr("Fast Scene: Could not capture the current scene display."),
			EditorToaster.SEVERITY_WARNING
		)
		return ""

	var longest_side := maxi(image.get_width(), image.get_height())
	if longest_side > THUMBNAIL_MAX_SIZE:
		var scale := float(THUMBNAIL_MAX_SIZE) / longest_side
		image.resize(
			maxi(1, roundi(image.get_width() * scale)),
			maxi(1, roundi(image.get_height() * scale)),
			Image.INTERPOLATE_LANCZOS
		)

	var absolute_directory := ProjectSettings.globalize_path(thumbnail_directory)
	if DirAccess.make_dir_recursive_absolute(absolute_directory) != OK:
		return ""

	var scene_name := scene_path.get_file().get_basename().validate_filename()
	var file_name := "%s_%s.webp" % [scene_name, Time.get_ticks_usec()]
	var thumbnail_path := thumbnail_directory.path_join(file_name)
	if image.save_webp(ProjectSettings.globalize_path(thumbnail_path), false, 0.8) != OK:
		return ""
	return thumbnail_path

func _capture_current_scene_image() -> Image:
	var editor_interface := plugin.get_editor_interface()
	if editor_interface.is_playing_scene():
		return _capture_embedded_game(editor_interface.get_base_control())
	var viewport := _get_current_editor_viewport()
	return viewport.get_texture().get_image() if viewport != null else null

func _capture_embedded_game(root: Node) -> Image:
	var game_control := _find_embedded_game_control(root)
	if game_control == null:
		return null
	var host_window := game_control.get_window()
	if host_window == null:
		return null
	var screen := host_window.current_screen
	var screen_image := DisplayServer.screen_get_image(screen)
	if screen_image == null or screen_image.is_empty():
		return null
	var screen_origin := DisplayServer.screen_get_position(screen)
	var global_rect := game_control.get_global_rect()
	var crop_rect := Rect2i(
		host_window.position + Vector2i(global_rect.position) - screen_origin,
		Vector2i(global_rect.size)
	)
	crop_rect = crop_rect.intersection(Rect2i(Vector2i.ZERO, screen_image.get_size()))
	if crop_rect.size.x <= 0 or crop_rect.size.y <= 0:
		return null
	return screen_image.get_region(crop_rect)

func _find_embedded_game_control(root: Node) -> Control:
	var candidates: Array[Control] = []
	_collect_game_controls(root, false, candidates)
	var best_control: Control
	var best_score := -1
	for control: Control in candidates:
		var area: int = int(control.size.x * control.size.y)
		var identity := (str(control.name) + " " + control.get_class()).to_lower()
		var score := area
		if "embeddedprocess" in identity or "embedded_process" in identity:
			score += 100000000
		elif "embed" in identity:
			score += 50000000
		if score > best_score:
			best_score = score
			best_control = control
	return best_control

func _collect_game_controls(node: Node, game_branch: bool, result: Array[Control]) -> void:
	var identity := (str(node.name) + " " + node.get_class()).to_lower()
	var is_game_branch := game_branch or "game" in identity or "embed" in identity
	if node is Control:
		var control := node as Control
		if is_game_branch and control.is_visible_in_tree() \
				and control.size.x >= 320.0 and control.size.y >= 180.0:
			result.append(control)
	for child: Node in node.get_children():
		_collect_game_controls(child, is_game_branch, result)

func _get_current_editor_viewport() -> Viewport:
	var editor_interface := plugin.get_editor_interface()
	if editor_interface.has_method("get_editor_viewport_2d"):
		var viewport_2d := editor_interface.call("get_editor_viewport_2d") as Viewport
		if _is_editor_viewport_visible(viewport_2d):
			return viewport_2d

	if editor_interface.has_method("get_editor_viewport_3d"):
		var largest_viewport: Viewport
		var largest_area := -1
		for index: int in range(4):
			var viewport_3d := editor_interface.call("get_editor_viewport_3d", index) as Viewport
			if _is_editor_viewport_visible(viewport_3d):
				var area: int = viewport_3d.size.x * viewport_3d.size.y
				if area > largest_area:
					largest_area = area
					largest_viewport = viewport_3d
		return largest_viewport
	return null

func _is_editor_viewport_visible(viewport: Viewport) -> bool:
	if viewport == null or viewport.size.x <= 0 or viewport.size.y <= 0:
		return false

	var ancestor := viewport.get_parent()
	while ancestor != null:
		if ancestor is CanvasItem and not (ancestor as CanvasItem).is_visible_in_tree():
			return false
		ancestor = ancestor.get_parent()
	return true

func _on_scene_changed(root: Node):
	add_current_scene_button.disabled = not root

func _on_filesystem_changed() -> void:
	for scene: Control in scenes_container.get_children():
		if scene == drop_preview:
			continue
		scene.refresh_resolved_scene_path()
	plugin.update_play_button()

func _on_stop_project_button_pressed() -> void:
	plugin.get_editor_interface().stop_playing_scene()

func _update_stop_project_button(is_playing: bool) -> void:
	stop_project_button.disabled = not is_playing

func _on_run_fast_scene_button_pressed() -> void:
	run_scene()

func _on_run_current_scene_button_pressed() -> void:
	plugin.get_editor_interface().play_current_scene()

func update_run_fast_scene_button() -> void:
	var selected_index := get_selected_scene()
	run_fast_scene_button.disabled = selected_index < 0
	if selected_index >= 0 and selected_index < scenes_container.get_child_count():
		run_fast_scene_button.disabled = scenes_container.get_child(selected_index).bound.disabled

func _on_scene_stack_tabs_tab_changed(tab: int) -> void:
	EditorInterface.get_editor_settings().set_project_metadata("quick_scenes", "selected_stack", tab)
	_update_visible_stack()
	_sync_stack_dropdown()
	plugin.update_play_button()

## 表示タブを前後へ1つ送る。端で止め、先頭と末尾をループさせない。
func _step_stack(step: int) -> void:
	var next_tab := clampi(scene_stack_tabs.current_tab + step, 0, scene_stack_tabs.tab_count - 1)
	if next_tab != scene_stack_tabs.current_tab:
		scene_stack_tabs.current_tab = next_tab

## 上下に送れる（ホイールで切替できる）ことが見た目で分かる▲▼アイコンを作る。
## エディターテーマの SpinBox 用アイコンは名前がバージョンで変わり、取れないと▼のままになったため自前で描く。
func _make_updown_icon(color: Color) -> Texture2D:
	var hex := color.to_html(false)
	var svg := """<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16">
<path d="M4 6.5 8 2.5 12 6.5Z" fill="#%s"/>
<path d="M4 9.5 8 13.5 12 9.5Z" fill="#%s"/>
</svg>""" % [hex, hex]
	var image := Image.new()
	image.load_svg_from_string(svg, EditorInterface.get_editor_scale())
	return ImageTexture.create_from_image(image)

func _build_stack_popup() -> void:
	stack_popup = PopupPanel.new()
	add_child(stack_popup)
	var root := VBoxContainer.new()
	stack_popup.add_child(root)

	var actions := HBoxContainer.new()
	root.add_child(actions)
	stack_new_button = _make_stack_action_button("New", "タブを追加します（最大%d個）。" % MAX_STACK_COUNT, actions)
	stack_new_button.pressed.connect(_on_add_stack_button_pressed)
	stack_rename_button = _make_stack_action_button("Rename", "選択中のタブ名を変更します。変更したタブが次回起動時の既定タブになります。", actions)
	stack_rename_button.pressed.connect(func() -> void:
		# 名前入力ダイアログと重ならないよう、この操作だけは一覧を閉じる。
		stack_popup.hide()
		_on_rename_stack_button_pressed())
	stack_delete_button = _make_stack_action_button("Delete", "選択中のタブを削除します。中のシーンは1つ前のタブへ移ります。", actions)
	stack_delete_button.pressed.connect(func() -> void:
		if scene_stack_tabs.tab_count > 1:
			_delete_stack(scene_stack_tabs.current_tab))
	stack_new_button.icon = get_theme_icon(&"Add", &"EditorIcons")
	stack_rename_button.icon = get_theme_icon(&"Rename", &"EditorIcons")
	stack_delete_button.icon = get_theme_icon(&"Remove", &"EditorIcons")

	root.add_child(HSeparator.new())

	stack_scroll = ScrollContainer.new()
	stack_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# スクロールできることが最初から分かるよう、件数が少なくてもバーを常に出す。
	stack_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	root.add_child(stack_scroll)
	stack_list = VBoxContainer.new()
	stack_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stack_scroll.add_child(stack_list)

func _make_stack_action_button(label: String, tooltip: String, parent: Control) -> Button:
	var button := Button.new()
	button.text = label
	button.tooltip_text = tooltip
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(button)
	return button

func _on_scene_stack_dropdown_pressed() -> void:
	_sync_stack_dropdown()
	var editor_scale := EditorInterface.get_editor_scale()
	var width := maxi(int(scene_stack_dropdown.size.x), int(240 * editor_scale))
	var popup_position := Vector2i(scene_stack_dropdown.get_screen_position() + Vector2(0, scene_stack_dropdown.size.y))
	# 高さ0で開くと中身の最小サイズまで自動で広がる。
	stack_popup.popup(Rect2i(popup_position, Vector2i(width, 0)))
	_scroll_to_current_stack.call_deferred()

func _scroll_to_current_stack() -> void:
	var current := scene_stack_tabs.current_tab
	if current >= 0 and current < stack_list.get_child_count():
		stack_scroll.ensure_control_visible(stack_list.get_child(current))

func _on_scene_stack_dropdown_gui_input(event: InputEvent) -> void:
	# 【罠】macOSのトラックパッド/Magic Mouseのスクロールはホイールボタンではなく
	# InputEventPanGesture で届く。ボタン判定だけだとMacでは一切切り替わらない。
	var pan := event as InputEventPanGesture
	if pan:
		_stack_pan_accumulated += pan.delta.y
		if absf(_stack_pan_accumulated) >= STACK_PAN_STEP:
			_step_stack(1 if _stack_pan_accumulated > 0.0 else -1)
			_stack_pan_accumulated = 0.0
		scene_stack_dropdown.accept_event()
		return
	var mouse_event := event as InputEventMouseButton
	if not mouse_event or not mouse_event.pressed:
		return
	# ホイールで隣のタブへ切替。下=次・上=前。端で止め、先頭と末尾をループさせない。
	if mouse_event.button_index == MOUSE_BUTTON_WHEEL_DOWN or mouse_event.button_index == MOUSE_BUTTON_WHEEL_UP:
		_step_stack(1 if mouse_event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -1)
		scene_stack_dropdown.accept_event()
		return
	if mouse_event.button_index != MOUSE_BUTTON_RIGHT:
		return

	context_stack = scene_stack_tabs.current_tab
	if context_stack < 0:
		return

	stack_context_menu.set_item_disabled(1, scene_stack_tabs.tab_count <= 1)
	stack_context_menu.position = Vector2i(scene_stack_dropdown.get_screen_position() + mouse_event.position)
	stack_context_menu.popup()
	scene_stack_dropdown.accept_event()

## TabBarの分類構成をプルダウン（ボタン表記と一覧ポップアップ）へ写す。件数・名前・選択が変わる箇所から必ず呼ぶ。
func _sync_stack_dropdown() -> void:
	if not is_instance_valid(scene_stack_dropdown) or stack_list == null:
		return
	scene_stack_dropdown.text = scene_stack_tabs.get_tab_title(scene_stack_tabs.current_tab)
	stack_new_button.disabled = scene_stack_tabs.tab_count >= MAX_STACK_COUNT
	stack_delete_button.disabled = scene_stack_tabs.tab_count <= 1

	for child in stack_list.get_children():
		stack_list.remove_child(child)
		child.queue_free()
	var group := ButtonGroup.new()
	for tab in scene_stack_tabs.tab_count:
		var item := CheckBox.new()
		item.button_group = group
		item.text = scene_stack_tabs.get_tab_title(tab)
		item.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		# 押しても一覧は閉じない。閉じるのは外側クリック時だけ（PopupPanelの既定動作）。
		item.pressed.connect(func() -> void: scene_stack_tabs.current_tab = tab)
		item.tooltip_text = "クリックで切替。ドラッグでタブの並び順を変更できます。"
		# ドラッグで並び替え。ドロップ先項目の上半分=前・下半分=後ろへ入れる。
		item.set_drag_forwarding(
			func(_pos: Vector2) -> Variant:
				var preview := Label.new()
				preview.text = item.text
				item.set_drag_preview(preview)
				return { "type": "quick_scene_stack", "tab": tab },
			func(_pos: Vector2, data: Variant) -> bool:
				return data is Dictionary and data.get("type", "") == "quick_scene_stack",
			func(pos: Vector2, data: Variant) -> void:
				var to := tab + (1 if pos.y >= item.size.y * 0.5 else 0)
				_move_stack.call_deferred(int(data["tab"]), to)
		)
		stack_list.add_child(item)
		# ツリー追加前にbutton_pressedを立てると選択中の印が付かないことがあったため、追加後に設定する。
		item.set_pressed_no_signal(tab == scene_stack_tabs.current_tab)

	var max_height := DROPDOWN_MAX_HEIGHT * EditorInterface.get_editor_scale()
	stack_scroll.custom_minimum_size.y = max_height
	if stack_popup.visible:
		# 追加・削除で件数が変わったぶん、開いたままポップアップの高さを合わせ直す。
		stack_popup.size.y = 0
		stack_popup.child_controls_changed()

func _on_stack_context_menu_id_pressed(id: int) -> void:
	if context_stack < 0:
		return

	match id:
		0:
			if scene_stack_tabs.tab_count <= 1:
				return
			_delete_stack(context_stack)
			context_stack = -1
		1:
			_open_rename_stack_dialog()

func _on_rename_stack_button_pressed() -> void:
	context_stack = scene_stack_tabs.current_tab
	if context_stack < 0:
		return
	_open_rename_stack_dialog()

func _open_rename_stack_dialog() -> void:
	rename_stack_edit.text = scene_stack_tabs.get_tab_title(context_stack)
	rename_stack_dialog.popup_centered(Vector2i(380, 120))
	rename_stack_edit.grab_focus()
	rename_stack_edit.select_all()

func _on_rename_stack_dialog_confirmed() -> void:
	if context_stack < 0 or context_stack >= scene_stack_tabs.tab_count:
		return

	var new_name := rename_stack_edit.text.strip_edges()
	if new_name.is_empty():
		return

	scene_stack_tabs.set_tab_title(context_stack, new_name)
	scene_stack_tabs.set_tab_tooltip(context_stack, "%sに登録したシーンを表示します。" % new_name)
	_save_stack_names()
	# 名前を付けたタブを既定タブにする。current_tabの変更でselected_stackへ保存され、次回起動時もこのタブが開く。
	scene_stack_tabs.current_tab = context_stack
	EditorInterface.get_editor_settings().set_project_metadata("quick_scenes", "selected_stack", context_stack)
	_update_visible_stack()
	_sync_stack_dropdown()
	context_stack = -1

func _on_add_stack_button_pressed() -> void:
	if scene_stack_tabs.tab_count >= MAX_STACK_COUNT:
		return

	var tab_number := scene_stack_tabs.tab_count + 1
	scene_stack_tabs.add_tab("Tab%02d" % tab_number)
	scene_stack_tabs.set_tab_tooltip(tab_number - 1, "Tab%02dに登録したシーンを表示します。" % tab_number)
	scene_stack_tabs.current_tab = tab_number - 1
	_save_stack_count()
	_save_stack_names()
	_sync_stack_dropdown()

## タブfromを挿入位置insert_at（移動前の添字基準）へ移し、所属シーンのstack_idと選択中タブを追従させる。
func _move_stack(from: int, insert_at: int) -> void:
	var count := scene_stack_tabs.tab_count
	var to := insert_at - (1 if insert_at > from else 0)
	if from < 0 or from >= count or to == from:
		return
	var order: Array[int] = []
	for i in count:
		order.append(i)
	order.remove_at(from)
	order.insert(clampi(to, 0, count - 1), from)

	var old_titles := _get_stack_names()
	var new_index_of := {}
	for i in count:
		new_index_of[order[i]] = i
		scene_stack_tabs.set_tab_title(i, old_titles[order[i]])
		scene_stack_tabs.set_tab_tooltip(i, "%sに登録したシーンを表示します。" % old_titles[order[i]])
	for scene: Control in _get_quick_scenes():
		scene.stack_id = new_index_of[scene.stack_id]

	var new_current: int = new_index_of[scene_stack_tabs.current_tab]
	if new_current != scene_stack_tabs.current_tab:
		scene_stack_tabs.current_tab = new_current
	EditorInterface.get_editor_settings().set_project_metadata("quick_scenes", "selected_stack", new_current)
	_save_stack_names()
	_update_visible_stack()
	_sync_stack_dropdown()
	save_scenes_with_dirty()

func _delete_stack(stack: int) -> void:
	var destination_stack := maxi(stack - 1, 0)
	for scene: Control in scenes_container.get_children():
		if scene == drop_preview:
			continue
		if scene.stack_id == stack:
			scene.stack_id = destination_stack
		elif scene.stack_id > stack:
			scene.stack_id -= 1

	scene_stack_tabs.remove_tab(stack)
	scene_stack_tabs.current_tab = mini(destination_stack, scene_stack_tabs.tab_count - 1)
	_update_visible_stack()
	_save_stack_count()
	_save_stack_names()
	_sync_stack_dropdown()
	save_scenes_with_dirty()

func _update_visible_stack() -> void:
	var current_stack := scene_stack_tabs.current_tab
	for scene: Control in scenes_container.get_children():
		if scene == drop_preview:
			continue
		scene.visible = scene.stack_id == current_stack

func _restore_stack_tabs() -> void:
	var local_saved_count: int = EditorInterface.get_editor_settings().get_project_metadata(
		"quick_scenes", "stack_count", DEFAULT_STACK_COUNT
	)
	var restored_count := saved_stack_count if saved_stack_count >= 0 else local_saved_count
	var required_count := DEFAULT_STACK_COUNT
	for data: Dictionary in scene_list:
		required_count = maxi(required_count, int(data.get("stack", 0)) + 1)

	var stack_count := clampi(maxi(restored_count, required_count), DEFAULT_STACK_COUNT, MAX_STACK_COUNT)
	while scene_stack_tabs.tab_count < stack_count:
		var tab_number := scene_stack_tabs.tab_count + 1
		scene_stack_tabs.add_tab("Tab%02d" % tab_number)

	var local_saved_names: PackedStringArray = EditorInterface.get_editor_settings().get_project_metadata(
		"quick_scenes", "stack_names", PackedStringArray()
	)
	var restored_names := saved_stack_names if not saved_stack_names.is_empty() else local_saved_names
	for tab in scene_stack_tabs.tab_count:
		var default_name := "Tab%02d" % (tab + 1)
		var tab_name := restored_names[tab].strip_edges() if tab < restored_names.size() else default_name
		if tab_name.is_empty():
			tab_name = default_name
		scene_stack_tabs.set_tab_title(tab, tab_name)
		scene_stack_tabs.set_tab_tooltip(tab, "%sに登録したシーンを表示します。" % tab_name)

func _save_stack_count() -> void:
	EditorInterface.get_editor_settings().set_project_metadata(
		"quick_scenes", "stack_count", scene_stack_tabs.tab_count
	)
	save_scenes()

func _save_stack_names() -> void:
	var stack_names := _get_stack_names()
	EditorInterface.get_editor_settings().set_project_metadata("quick_scenes", "stack_names", stack_names)
	save_scenes()

func _get_stack_names() -> PackedStringArray:
	var stack_names := PackedStringArray()
	for tab in scene_stack_tabs.tab_count:
		stack_names.append(scene_stack_tabs.get_tab_title(tab))
	return stack_names

func _update_layout(layout: int) -> void:
	if not is_node_ready():
		await ready
	
	for scene in scenes_container.get_children():
		scene.update_layout(layout)

func _scene_can_drop(at_position: Vector2, data: Variant) -> bool:
	var type: String = data.get("type", "")
	if type != "quick_scene":
		return false
	
	if not drop_preview.get_parent():
		scenes_container.add_child(drop_preview)
	
	var first_visible_scene: Control
	var visible_bottom := -INF
	for scene: Control in scenes_container.get_children():
		if not scene.visible:
			continue
		if scene != drop_preview:
			if first_visible_scene == null:
				first_visible_scene = scene
			visible_bottom = maxf(visible_bottom, scene.position.y + scene.size.y)
		
		if Rect2(Vector2(), scene.size).has_point(scene.get_local_mouse_position()):
			if scene == drop_preview:
				return true

			# 縦1列では上下、同じ行に複数項目がある場合は左右の半分で
			# 「前／後」を決め、項目間へ狙って挿入できるようにする。
			var local_mouse := scene.get_local_mouse_position()
			var insert_after := (
				local_mouse.x >= scene.size.x * 0.5
				if _scene_has_horizontal_neighbor(scene)
				else local_mouse.y >= scene.size.y * 0.5
			)
			var scene_index := scene.get_index()
			var target_index := scene_index + (1 if insert_after else 0)
			if drop_preview.get_index() < target_index:
				target_index -= 1
			# 同じ挿入位置へのmove_child()でもContainerの再ソートが走るため、
			# ドラッグ中の連続呼び出しによるちらつきを避ける。
			if drop_preview.get_index() != target_index:
				scenes_container.move_child(drop_preview, target_index)
			return true
	
	# 項目間の余白や、ドラッグ元を隠した跡では現在位置を維持する。
	# 一覧の上端／下端を実際に越えたときだけ先頭／末尾へ移動する。
	if first_visible_scene != null and at_position.y < first_visible_scene.position.y:
		var first_index := first_visible_scene.get_index()
		if drop_preview.get_index() < first_index:
			first_index -= 1
		if drop_preview.get_index() != first_index:
			scenes_container.move_child(drop_preview, first_index)
	elif at_position.y > visible_bottom:
		var last_index := scenes_container.get_child_count() - 1
		if drop_preview.get_index() != last_index:
			scenes_container.move_child(drop_preview, last_index)
	
	return true

func _scene_has_horizontal_neighbor(scene: Control) -> bool:
	for other: Control in scenes_container.get_children():
		if other == scene or other == drop_preview or not other.visible:
			continue
		if absf(other.position.y - scene.position.y) < 1.0:
			return true
	return false

func _scene_drop(at_position: Vector2, data: Variant) -> void:
	var dragged_scene: Node = data["scene"]
	var old_index := dragged_scene.get_index()
	var new_index := drop_preview.get_index()
	scenes_container.remove_child(drop_preview)
	# 移動元が挿入位置より前にある場合、その項目を抜く分だけ添字が1つ詰まる。
	if old_index < new_index:
		new_index -= 1
	
	var undo_redo := EditorInterface.get_editor_undo_redo()
	undo_redo.create_action(tr("Move Fast Scene"), UndoRedo.MERGE_DISABLE, null, false, false)
	undo_redo.add_do_method(scenes_container, &"move_child", dragged_scene, new_index)
	undo_redo.add_do_method(self, &"save_scenes_with_dirty")
	undo_redo.add_undo_method(scenes_container, &"move_child", dragged_scene, dragged_scene.get_index())
	undo_redo.add_undo_method(self, &"save_scenes_with_dirty")
	undo_redo.commit_action()

func _on_style_dialog_visibility_changed() -> void:
	if not style_dialog.visible:
		save_scenes_with_dirty()
