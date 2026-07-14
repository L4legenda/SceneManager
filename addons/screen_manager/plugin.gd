@tool
extends EditorPlugin

const AUTOLOAD_NAME := "ScreenManager"
const AUTOLOAD_PATH := "res://addons/screen_manager/screen_manager.gd"
const ScreenManagerEditor := preload("res://addons/screen_manager/screen_manager_editor.gd")

var _editor_view: Control
func _enter_tree() -> void:
	if not ProjectSettings.has_setting("autoload/%s" % AUTOLOAD_NAME):
		add_autoload_singleton(AUTOLOAD_NAME, AUTOLOAD_PATH)

	_editor_view = ScreenManagerEditor.new()
	_editor_view.name = "ScreenManager"
	_editor_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_editor_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	get_editor_interface().get_editor_main_screen().add_child(_editor_view)
	_editor_view.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_editor_view.hide()


func _exit_tree() -> void:
	if is_instance_valid(_editor_view):
		if _editor_view.has_method("save_graph"):
			_editor_view.call("save_graph")
		_editor_view.queue_free()


func _has_main_screen() -> bool:
	return true


func _make_visible(visible: bool) -> void:
	if is_instance_valid(_editor_view):
		_editor_view.visible = visible
		if _editor_view.has_method("set_plugin_visible"):
			_editor_view.call("set_plugin_visible", visible)


func _get_plugin_name() -> String:
	return "ScreenManager"


func _get_plugin_icon() -> Texture2D:
	return get_editor_interface().get_base_control().get_theme_icon("GraphEdit", "EditorIcons")
