@tool
extends PanelContainer
## Quick Scenesのシーン項目1件を管理するコンポーネント。
## QuickScene.tscnのルートに付き、QuickSceneDockから登録・実行・編集・並べ替え操作を受け取る。

@onready var reorder: Button = %Reorder
## 登録パスの表示専用ラベル（下段）。値の実体は scene_path が持つ。
@onready var path_label: Label = %PathLabel
@onready var run: Button = %Run
@onready var edit: Button = %Edit
@onready var bound: CheckBox = %Bound
@onready var delete: Button = %Delete
@onready var quick_open: Button = %QuickOpen
@onready var show_in_filesystem: Button = %ShowInFileSystem
@onready var copy_path: Button = %CopyPath
@onready var custom_icon: TextureRect = %CustomIcon
@onready var border: Panel = %Border
@onready var edit_style: Button = %EditStyle

var dock: EditorDock
var style: Dictionary
var stack_id: int
var scene_uid: int = ResourceUID.INVALID_ID
var reference_missing: bool
## 登録シーンの res:// パス（UIDから解決済み）。パス欄の直接入力は廃止し、Quick Open／ドロップでだけ変わる。
var scene_path: String

signal request_save
signal request_edit
signal current_changed

## 上段で並び順を入れ替えられる要素（ノード名）。Reorderは項目ごとの並べ替えハンドルなので常に先頭固定。
const ORDERABLE_NODES: PackedStringArray = ["ShowInFileSystem", "CopyPath", "QuickOpen", "Delete"]
const ICON_DRAG_TYPE := "quick_scene_icon"

func _ready() -> void:
	if is_part_of_edited_scene():
		return

	# パス欄を廃止したので、シーンファイルのドロップは項目全体で受ける。
	set_drag_forwarding(Callable(), can_drop_data, drop_data)
	# ツールチップ用にマウスを受けるラベルが親へのドロップを遮らないよう、同じ処理へ転送する。
	path_label.set_drag_forwarding(Callable(), can_drop_data, drop_data)
	reorder.set_drag_forwarding(start_reorder, Callable(), Callable())
	# 編集ボタンは普段透明にし、サムネにホバーした時だけ出す（サムネの絵を邪魔しないため）。
	# expand_iconで20px枠へ縮めるとアイコンが点に潰れたため、原寸の16pxアイコンを24px枠で出す。
	var thumbnail: Control = edit_style.get_parent()
	# 【罠】親の mouse_exited は「子（EditStyle）へマウスが乗った時」にも飛ぶ。
	# entered/exited をそのまま true/false へ繋ぐと、鉛筆を押しに行った瞬間に消えてしまう。
	# そのため両方の出入りをまとめて受け、サムネ矩形内にマウスがあるかで判定し直す。
	for hover_source: Control in [thumbnail, edit_style]:
		hover_source.mouse_entered.connect(_refresh_edit_style_shown)
		hover_source.mouse_exited.connect(_refresh_edit_style_shown)
	# アイコンはドラッグで並び順を変えられる。クリックはドラッグ閾値を超えない限り通常どおり押下になる。
	for button: Button in [show_in_filesystem, copy_path, quick_open, delete]:
		button.set_drag_forwarding(_start_icon_drag.bind(button), _can_drop_icon.bind(button), _drop_icon.bind(button))

func setup(d: Node, data: Dictionary):
	dock = d
	stack_id = int(data.get("stack", 0))
	
	var path: String = data["path"]
	if path.begins_with("uid://"):
		scene_uid = ResourceUID.text_to_id(path)
		# 削除・作り直し済みのUIDへget_id_path()を呼ぶと、参照切れ表示へ進む前に
		# ResourceUIDがUnrecognized UIDエラーを出す。登録済みか確認してから解決する。
		if scene_uid != ResourceUID.INVALID_ID and ResourceUID.has_id(scene_uid):
			path = ResourceUID.get_id_path(scene_uid)
	else:
		scene_uid = ResourceLoader.get_resource_uid(path)
	
	scene_path = path
	bound.set_pressed_no_signal(data.get("fast", false))
	
	style = data["style"]
	apply_style()
	
	apply_icon_order(dock.icon_order)
	bound.pressed.connect(dock.update_selected.bind(self))
	run.pressed.connect(dock.run_scene.bind(self))
	edit.pressed.connect(dock.edit_scene.bind(self))
	_on_path_text_changed(path, false)

func _notification(what: int) -> void:
	if is_part_of_edited_scene():
		return
	
	match what:
		NOTIFICATION_THEME_CHANGED:
			if not is_node_ready():
				await ready
			
			reorder.icon = get_theme_icon(&"TripleBar", &"EditorIcons")
			run.icon = get_theme_icon(&"Play", &"EditorIcons")
			edit.icon = get_theme_icon(&"Edit", &"EditorIcons")
			quick_open.icon = get_theme_icon(&"LoadQuick", &"EditorIcons")
			show_in_filesystem.icon = get_theme_icon(&"Filesystem", &"EditorIcons")
			copy_path.icon = get_theme_icon(&"ActionCopy", &"EditorIcons")
			delete.icon = get_theme_icon(&"Remove", &"EditorIcons")
			# サムネ全面を覆うホバー時の鉛筆は絵を隠すため、右上に小さな鉛筆を常時薄く出す形にした。
			edit_style.icon = get_theme_icon(&"Edit", &"EditorIcons")
			apply_style()
			_update_reference_status()
		
		NOTIFICATION_DRAG_END:
			# 並べ替え開始時に隠した自分だけを復元する。
			# show() だとドラッグ終了通知を受けた別タブの項目まで表示され、
			# HFlowContainer に全タブの項目が混在してレイアウトが崩れる。
			if is_instance_valid(dock) and is_instance_valid(dock.scene_stack_tabs):
				visible = stack_id == dock.scene_stack_tabs.current_tab

func can_drop_data(at_position: Vector2, data) -> bool:
	if not data is Dictionary:
		return false
	if data.get("type", "") == "files" and "files" in data:
		if data.files.size() == 1:
			if data.files[0].get_extension() == "tscn" or data.files[0].get_extension() == "scn":
				return true
	
	return false

func drop_data(at_position: Vector2, data) -> void:
	dock.set_scene_path(self, data.files[0])
	# FileSystem側のドラッグ終了処理で別タブへ切り替わることがあるため、
	# ドロップ先の項目が所属するタブをフレーム末尾で復元する。
	dock.call_deferred(&"restore_stack_after_file_drop", stack_id)

func set_scene_path(path: String):
	scene_path = path
	_on_path_text_changed(path)

func get_resolved_scene_path() -> String:
	if scene_uid != ResourceUID.INVALID_ID and ResourceUID.has_id(scene_uid):
		var resolved_path := ResourceUID.get_id_path(scene_uid)
		if not resolved_path.is_empty():
			return resolved_path
	return scene_path

func get_stored_scene_path() -> String:
	if scene_uid != ResourceUID.INVALID_ID:
		return ResourceUID.id_to_text(scene_uid)
	return scene_path

func refresh_resolved_scene_path() -> void:
	scene_path = get_resolved_scene_path()
	_on_path_text_changed(scene_path, false)

func _on_path_text_changed(new_text: String, save := true) -> void:
	var invalid: bool
	if save:
		scene_uid = ResourceLoader.get_resource_uid(new_text)
	
	if not ResourceLoader.exists(new_text):
		invalid = true
	
	if not invalid:
		var res := load(new_text) as PackedScene
		invalid = not res
	
	reference_missing = invalid and not new_text.is_empty()
	_update_reference_status()

	bound.disabled = invalid
	run.disabled = invalid
	edit.disabled = invalid
	show_in_filesystem.disabled = invalid
	copy_path.disabled = new_text.is_empty()

	if save:
		request_save.emit()
	
	if bound.button_pressed:
		current_changed.emit()

## パスは項目幅に収まらない分を「…」で省略し（Labelのclip_text＋省略設定）、全文はツールチップで見せる。
func _update_reference_status() -> void:
	if not is_instance_valid(path_label):
		return

	if reference_missing:
		path_label.text = "⚠ " + scene_path
		path_label.add_theme_color_override(&"font_color", get_theme_color(&"error_color", &"Editor"))
		path_label.tooltip_text = "参照切れ: 登録したシーンが削除されたか、UIDから現在位置を特定できません。\n別のシーンを選択またはドロップして修復してください。\n保存されているパス: %s" % scene_path
		return

	path_label.text = scene_path if not scene_path.is_empty() else "(No Scene)"
	path_label.remove_theme_color_override(&"font_color")
	path_label.tooltip_text = "登録シーンのパスです。Quick Openまたはシーンファイルのドロップで変更できます。\n現在のパス: %s" % scene_path

func _on_quick_open_pressed() -> void:
	EditorInterface.popup_quick_open(_quick_open_callback, ["PackedScene"])

func _quick_open_callback(path: String):
	if not path.is_empty():
		dock.set_scene_path(self, path)

func _on_show_in_file_system_pressed() -> void:
	var path := get_resolved_scene_path()
	if ResourceLoader.exists(path):
		EditorInterface.get_file_system_dock().navigate_to_path(path)

func _on_copy_path_pressed() -> void:
	# 保存形式のuid://ではなく、人が読めて他ツールにも貼れるres://パスをコピーする。
	var path := get_resolved_scene_path()
	if path.is_empty():
		return
	DisplayServer.clipboard_set(path)
	EditorInterface.get_editor_toaster().push_toast("Copied: %s" % path, EditorToaster.SEVERITY_INFO)

## 上段の要素をorder（ORDERABLE_NODESのノード名列）の順に並べる。Reorderの直後から詰める。
func apply_icon_order(order: PackedStringArray) -> void:
	var row := reorder.get_parent()
	var index := reorder.get_index() + 1
	for node_name in order:
		var node := row.get_node_or_null(NodePath(node_name))
		if node:
			row.move_child(node, index)
			index += 1

func _start_icon_drag(_pos: Vector2, button: Button) -> Variant:
	var preview := Button.new()
	preview.icon = button.icon
	set_drag_preview(preview)
	return { "type": ICON_DRAG_TYPE, "name": String(button.name) }

func _can_drop_icon(_pos: Vector2, data: Variant, target: Control) -> bool:
	return data is Dictionary and data.get("type", "") == ICON_DRAG_TYPE and data.get("name", "") != String(target.name)

## ドロップ先の左半分なら前、右半分なら後ろへ挿入する。変更は全項目へ共通で反映される。
func _drop_icon(pos: Vector2, data: Variant, target: Control) -> void:
	dock.move_icon(data["name"], String(target.name), pos.x >= target.size.x * 0.5)

func update_layout(_layout: EditorDock.DockLayout):
	# ラベルの文字幅で項目全体が広がると、上段の操作アイコンの位置までずれるため常に省略可能にする。
	bound.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS

func apply_style():
	# サムネイル上の表示名バーは廃止（パスは下段に出すため）。アイコンはシーン追加時に自動生成したサムネイルのみ。手動の画像割り当ては廃止した。
	custom_icon.texture = _load_thumbnail(style.get("thumbnail", ""))
	
	border.visible = style.get("show_border", false)
	border.modulate = Color(style.get("border_color", "ffffff"))

func _load_thumbnail(path: String) -> Texture2D:
	if path.is_empty() or not FileAccess.file_exists(path):
		return null
	# 生成直後のキャッシュはResourceLoaderのインポート完了を待たず表示したい。
	# Image.load_from_file() は res:// に対して「exportでは動かない」と警告するため、
	# WebPのバイト列を直接デコードする。これはエディター専用キャッシュでexport対象外。
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null
	var bytes := file.get_buffer(file.get_length())
	file.close()
	var image := Image.new()
	if image.load_webp_from_buffer(bytes) != OK or image.is_empty():
		return null
	return ImageTexture.create_from_image(image)

func start_reorder(pos: Vector2) -> Variant:
	set_drag_preview(duplicate())
	hide()
	return { "type": "quick_scene", "scene": self }

func _on_delete_pressed() -> void:
	dock.remove_scene(self)

## サムネ矩形（＝鉛筆ボタンを含む範囲）にマウスがあるかだけで表示を決める。
## mouse_exited の直後はまだ古いホバー状態のことがあるため、フレーム末尾で評価する。
func _refresh_edit_style_shown() -> void:
	call_deferred(&"_apply_edit_style_shown")

func _apply_edit_style_shown() -> void:
	if not is_instance_valid(edit_style):
		return
	var thumbnail: Control = edit_style.get_parent()
	var shown := thumbnail.get_global_rect().has_point(thumbnail.get_global_mouse_position())
	# visibleを切ると押せなくなるので、透明度だけで出し入れする。
	if shown and get_viewport().gui_is_dragging():
		return
	edit_style.modulate.a = 1.0 if shown else 0.0

func _on_edit_style_pressed() -> void:
	request_edit.emit()
