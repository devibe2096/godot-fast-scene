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
	if edited_scene == null:
		return
	edited_scene.style["name"] = new_text
	edited_scene.apply_style()
	edited_scene.request_save.emit()

func _on_show_border_pressed() -> void:
	if edited_scene == null:
		return
	edited_scene.style["show_border"] = show_border.button_pressed
	edited_scene.apply_style()
	edited_scene.request_save.emit()

func _on_color_edit_color_changed(color: Color) -> void:
	if edited_scene == null:
		return
	edited_scene.style["border_color"] = color_edit.color.to_html(false)
	edited_scene.apply_style()
	edited_scene.request_save.emit()
