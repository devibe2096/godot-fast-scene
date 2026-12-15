@tool
extends AcceptDialog

@onready var name_edit: LineEdit = %NameEdit
@onready var show_border: CheckBox = %ShowBorder
@onready var color_edit: ColorPickerButton = %ColorEdit

var edited_scene

func _init() -> void:
	if not is_part_of_edited_scene():
		hide()

func show_dialog(for_scene):
	edited_scene = null
	
	var style: Dictionary = for_scene.style
	name_edit.text = style.get("name", "")
	
	show_border.button_pressed = style.get("show_border", false)
	color_edit.color = Color(style.get("border_color", "ffffff"))
	
	edited_scene = for_scene
	
	reset_size()
	popup_centered()

func _on_name_edit_text_changed(new_text: String) -> void:
	_set_style_value("name", new_text)

func _on_show_border_pressed() -> void:
	_set_style_value("show_border", show_border.button_pressed)

func _on_color_edit_color_changed(_color: Color) -> void:
	_set_style_value("border_color", color_edit.color.to_html(false))

## 編集中の項目のスタイルを1つ書き換え、見た目へ反映して保存を依頼する。
func _set_style_value(key: String, value: Variant) -> void:
	if edited_scene == null:
		return
	edited_scene.style[key] = value
	edited_scene.apply_style()
	edited_scene.request_save.emit()
