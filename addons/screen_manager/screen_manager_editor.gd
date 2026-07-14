@tool
extends VBoxContainer

const START_NODE_NAME := &"Start"
const END_NODE_NAME := &"End"
const PORT_TYPE := 0
const START_BASE_HEIGHT := 140.0
const SIGNAL_ROW_HEIGHT := 32.0
const GRAPH_DATA_PATH := "res://screen_manager_graph.json"

var _graph: GraphEdit
var _start_node: GraphNode
var _end_node: GraphNode
var _scene_picker: EditorResourcePicker
var _signal_menu: MenuButton
var _signal_rows: Array[Control] = []
var _selected_signals: Array[String] = []
var _context_menu: PopupMenu
var _context_graph_position := Vector2.ZERO
var _screen_nodes: Dictionary = {}
var _screen_node_counter := 0
var _save_timer: Timer
var _is_loading := false
var _saved_scroll_offset := Vector2.ZERO
var _track_scroll_changes := false


func _ready() -> void:
	_build_interface()
	_load_graph.call_deferred()


func _build_interface() -> void:
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = 0.2
	_save_timer.timeout.connect(save_graph)
	add_child(_save_timer)

	var toolbar := HBoxContainer.new()
	add_child(toolbar)

	var description := Label.new()
	description.text = "Choose a scene and one or more signals that finish it."
	description.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	toolbar.add_child(description)

	var reset_button := Button.new()
	reset_button.text = "Reset layout"
	reset_button.tooltip_text = "Return Start and End to their default positions."
	reset_button.pressed.connect(_reset_layout)
	toolbar.add_child(reset_button)

	_graph = GraphEdit.new()
	_graph.name = "GraphEditor"
	_graph.custom_minimum_size = Vector2(0.0, 400.0)
	_graph.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_graph.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_graph.show_grid = true
	_graph.snapping_enabled = true
	_graph.right_disconnects = true
	_graph.connection_request.connect(_on_connection_request)
	_graph.disconnection_request.connect(_on_disconnection_request)
	_graph.gui_input.connect(_on_graph_gui_input)
	_graph.scroll_offset_changed.connect(_on_scroll_offset_changed)
	add_child(_graph)

	_context_menu = PopupMenu.new()
	_context_menu.add_item("Создать новый узел", 0)
	_context_menu.id_pressed.connect(_on_context_menu_pressed)
	add_child(_context_menu)

	_create_start_node()
	_create_end_node()
	_start_node.position_offset_changed.connect(_queue_save)
	_end_node.position_offset_changed.connect(_queue_save)
	_reset_layout()
	_reset_layout.call_deferred()


func _create_start_node() -> void:
	_start_node = GraphNode.new()
	_start_node.name = START_NODE_NAME
	_start_node.title = "Start"
	_start_node.custom_minimum_size = Vector2(390.0, START_BASE_HEIGHT)
	_start_node.resizable = false

	var scene_row := HBoxContainer.new()
	scene_row.custom_minimum_size.y = 36.0
	scene_row.add_theme_constant_override("separation", 8)
	_start_node.add_child(scene_row)

	var scene_label := Label.new()
	scene_label.text = "Scene"
	scene_label.custom_minimum_size.x = 58.0
	scene_row.add_child(scene_label)

	_scene_picker = EditorResourcePicker.new()
	_scene_picker.base_type = "PackedScene"
	_scene_picker.editable = true
	_scene_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scene_picker.tooltip_text = "Drop a .tscn file here or choose one from the resource picker."
	_scene_picker.resource_changed.connect(_on_scene_changed)
	scene_row.add_child(_scene_picker)
	_start_node.set_slot(0, false, PORT_TYPE, Color.WHITE, false, PORT_TYPE, Color.WHITE)

	var signal_row := HBoxContainer.new()
	signal_row.custom_minimum_size.y = 36.0
	signal_row.add_theme_constant_override("separation", 8)
	_start_node.add_child(signal_row)

	var signal_label := Label.new()
	signal_label.text = "Signals"
	signal_label.custom_minimum_size.x = 58.0
	signal_row.add_child(signal_label)

	_signal_menu = MenuButton.new()
	_signal_menu.text = "Select a scene first"
	_signal_menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_signal_menu.disabled = true
	_signal_menu.tooltip_text = "Select one or more signals exposed by the root node of the scene."
	var popup := _signal_menu.get_popup()
	popup.hide_on_checkable_item_selection = false
	popup.id_pressed.connect(_on_signal_toggled)
	signal_row.add_child(_signal_menu)
	_start_node.set_slot(1, false, PORT_TYPE, Color.WHITE, false, PORT_TYPE, Color.WHITE)
	_graph.add_child(_start_node)


func _create_end_node() -> void:
	_end_node = GraphNode.new()
	_end_node.name = END_NODE_NAME
	_end_node.title = "End"
	_end_node.custom_minimum_size = Vector2(230.0, 90.0)
	_end_node.resizable = false

	var row := Label.new()
	row.custom_minimum_size.y = 36.0
	row.text = "Scene finished"
	row.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_end_node.add_child(row)
	_end_node.set_slot(0, true, PORT_TYPE, Color.WHITE, false, PORT_TYPE, Color.WHITE)
	_graph.add_child(_end_node)


func _on_scene_changed(resource: Resource) -> void:
	_disconnect_start_connections()
	_clear_signal_rows()
	_queue_save()
	var popup := _signal_menu.get_popup()
	popup.clear()

	var packed_scene := resource as PackedScene
	if packed_scene == null:
		_set_signal_menu_empty("Select a scene first")
		return
	_set_project_main_scene(packed_scene)

	var scene_root := packed_scene.instantiate()
	if scene_root == null:
		_set_signal_menu_empty("Could not read scene")
		return

	var signal_names: Array[String] = []
	for signal_info: Dictionary in scene_root.get_signal_list():
		var signal_name := String(signal_info.get("name", ""))
		if not signal_name.is_empty():
			signal_names.append(signal_name)
	scene_root.free()

	signal_names.sort()
	if signal_names.is_empty():
		_set_signal_menu_empty("No signals found on scene root")
		return

	for index in signal_names.size():
		popup.add_check_item(signal_names[index], index)
	_signal_menu.text = "Select signals…"
	_signal_menu.disabled = false
	_queue_save()


func _set_project_main_scene(packed_scene: PackedScene) -> void:
	var scene_path := packed_scene.resource_path
	if scene_path.is_empty():
		push_warning("ScreenManager: the selected scene must be saved before it can become the main scene.")
		return

	ProjectSettings.set_setting("application/run/main_scene", scene_path)
	var error := ProjectSettings.save()
	if error != OK:
		push_error("ScreenManager: failed to save the main scene to project.godot (error %d)." % error)


func _on_signal_toggled(id: int) -> void:
	var popup := _signal_menu.get_popup()
	var item_index := popup.get_item_index(id)
	if item_index < 0:
		return
	popup.set_item_checked(item_index, not popup.is_item_checked(item_index))
	_rebuild_signal_ports()
	_queue_save()


func _rebuild_signal_ports() -> void:
	var saved_connections := _get_start_connections_by_signal()
	_disconnect_start_connections()
	_clear_signal_rows()

	var popup := _signal_menu.get_popup()
	for index in popup.item_count:
		if not popup.is_item_checked(index):
			continue
		var signal_name := popup.get_item_text(index)
		_selected_signals.append(signal_name)

		var row := HBoxContainer.new()
		row.custom_minimum_size.y = SIGNAL_ROW_HEIGHT
		var label := Label.new()
		label.text = signal_name
		label.tooltip_text = signal_name
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		_start_node.add_child(row)
		_signal_rows.append(row)

		var slot_index := _start_node.get_child_count() - 1
		_start_node.set_slot(slot_index, false, PORT_TYPE, Color.WHITE, true, PORT_TYPE, Color("65c8ff"))

	var count := _selected_signals.size()
	_signal_menu.text = "Select signals…" if count == 0 else "Selected: %d" % count
	_start_node.custom_minimum_size.y = START_BASE_HEIGHT + SIGNAL_ROW_HEIGHT * count
	_start_node.reset_size.call_deferred()

	for saved_connection: Dictionary in saved_connections:
		var output_port := _selected_signals.find(saved_connection["signal"])
		if output_port >= 0:
			_graph.connect_node(
				START_NODE_NAME,
				output_port,
				saved_connection["to_node"],
				int(saved_connection["to_port"]),
				true
			)


func _clear_signal_rows() -> void:
	_selected_signals.clear()
	for row in _signal_rows:
		_start_node.remove_child(row)
		row.queue_free()
	_signal_rows.clear()
	_start_node.custom_minimum_size.y = START_BASE_HEIGHT
	_start_node.reset_size.call_deferred()


func _set_signal_menu_empty(text: String) -> void:
	_signal_menu.get_popup().clear()
	_signal_menu.text = text
	_signal_menu.disabled = true


func _get_start_connections_by_signal() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for connection: Dictionary in _graph.get_connection_list():
		if StringName(connection.get("from_node", &"")) != START_NODE_NAME:
			continue
		var output_port := int(connection.get("from_port", -1))
		if output_port >= 0 and output_port < _selected_signals.size():
			result.append({
				"signal": _selected_signals[output_port],
				"to_node": connection.get("to_node"),
				"to_port": connection.get("to_port"),
			})
	return result


func _on_connection_request(from_node: StringName, from_port: int, to_node: StringName, to_port: int) -> void:
	if from_node == END_NODE_NAME or to_node == START_NODE_NAME or from_node == to_node:
		return
	if _graph.get_node_or_null(NodePath(String(from_node))) == null:
		return
	if _graph.get_node_or_null(NodePath(String(to_node))) == null:
		return
	_disconnect_output_connections(from_node, from_port)
	_graph.connect_node(from_node, from_port, to_node, to_port)
	_queue_save()


func _on_disconnection_request(from_node: StringName, from_port: int, to_node: StringName, to_port: int) -> void:
	_graph.disconnect_node(from_node, from_port, to_node, to_port)
	_queue_save()


func _on_graph_gui_input(event: InputEvent) -> void:
	var mouse_event := event as InputEventMouseButton
	if mouse_event == null or not mouse_event.pressed or mouse_event.button_index != MOUSE_BUTTON_RIGHT:
		return

	var connection := _graph.get_closest_connection_at_point(mouse_event.position, 10.0)
	if not connection.is_empty():
		_graph.disconnect_node(
			connection.get("from_node"),
			int(connection.get("from_port", 0)),
			connection.get("to_node"),
			int(connection.get("to_port", 0))
		)
		_graph.accept_event()
		_queue_save()
		return

	_context_graph_position = (_graph.scroll_offset + mouse_event.position) / _graph.zoom
	var popup_position := Vector2i(_graph.get_screen_position() + mouse_event.position)
	_context_menu.popup(Rect2i(popup_position, Vector2i.ZERO))
	_graph.accept_event()


func _on_context_menu_pressed(id: int) -> void:
	if id == 0:
		_create_screen_node(_context_graph_position)
		_queue_save()


func _create_screen_node(graph_position: Vector2, requested_name: StringName = &"") -> GraphNode:
	var node_name := requested_name
	if node_name.is_empty():
		_screen_node_counter += 1
		node_name = StringName("Screen_%d" % _screen_node_counter)
	else:
		var suffix := String(node_name).trim_prefix("Screen_").to_int()
		_screen_node_counter = maxi(_screen_node_counter, suffix)
	var screen_node := GraphNode.new()
	screen_node.name = node_name
	screen_node.title = "Screen %d" % _screen_node_counter
	screen_node.custom_minimum_size = Vector2(390.0, START_BASE_HEIGHT)
	screen_node.resizable = false

	var scene_row := HBoxContainer.new()
	scene_row.custom_minimum_size.y = 36.0
	scene_row.add_theme_constant_override("separation", 8)
	screen_node.add_child(scene_row)

	var scene_label := Label.new()
	scene_label.text = "Scene"
	scene_label.custom_minimum_size.x = 58.0
	scene_row.add_child(scene_label)

	var scene_picker := EditorResourcePicker.new()
	scene_picker.base_type = "PackedScene"
	scene_picker.editable = true
	scene_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scene_picker.tooltip_text = "Choose the scene represented by this node."
	scene_picker.resource_changed.connect(_on_screen_scene_changed.bind(node_name))
	scene_row.add_child(scene_picker)
	screen_node.set_slot(0, true, PORT_TYPE, Color("8ee28e"), false, PORT_TYPE, Color.WHITE)

	var signal_row := HBoxContainer.new()
	signal_row.custom_minimum_size.y = 36.0
	signal_row.add_theme_constant_override("separation", 8)
	screen_node.add_child(signal_row)

	var signal_label := Label.new()
	signal_label.text = "Signals"
	signal_label.custom_minimum_size.x = 58.0
	signal_row.add_child(signal_label)

	var signal_menu := MenuButton.new()
	signal_menu.text = "Select a scene first"
	signal_menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	signal_menu.disabled = true
	signal_menu.tooltip_text = "Select one or more signals exposed by the root node of the scene."
	var popup := signal_menu.get_popup()
	popup.hide_on_checkable_item_selection = false
	popup.id_pressed.connect(_on_screen_signal_toggled.bind(node_name))
	signal_row.add_child(signal_menu)
	screen_node.set_slot(1, false, PORT_TYPE, Color.WHITE, false, PORT_TYPE, Color.WHITE)

	_screen_nodes[node_name] = {
		"node": screen_node,
		"scene_picker": scene_picker,
		"signal_menu": signal_menu,
		"signal_rows": [],
		"selected_signals": [],
	}
	_graph.add_child(screen_node)
	screen_node.position_offset = graph_position
	screen_node.position_offset_changed.connect(_queue_save)
	return screen_node


func _on_screen_scene_changed(resource: Resource, node_name: StringName) -> void:
	if not _screen_nodes.has(node_name):
		return
	_disconnect_connections_from_node(node_name)
	_clear_screen_signal_rows(node_name)
	_queue_save()

	var data: Dictionary = _screen_nodes[node_name]
	var screen_node := data["node"] as GraphNode
	var signal_menu := data["signal_menu"] as MenuButton
	var popup := signal_menu.get_popup()
	popup.clear()

	var packed_scene := resource as PackedScene
	if packed_scene == null:
		_set_screen_signal_menu_empty(node_name, "Select a scene first")
		return

	var scene_root := packed_scene.instantiate()
	if scene_root == null:
		_set_screen_signal_menu_empty(node_name, "Could not read scene")
		return

	var signal_names: Array[String] = []
	for signal_info: Dictionary in scene_root.get_signal_list():
		var signal_name := String(signal_info.get("name", ""))
		if not signal_name.is_empty():
			signal_names.append(signal_name)
	scene_root.free()

	signal_names.sort()
	screen_node.title = packed_scene.resource_path.get_file().get_basename()
	if signal_names.is_empty():
		_set_screen_signal_menu_empty(node_name, "No signals found on scene root")
		return

	for index in signal_names.size():
		popup.add_check_item(signal_names[index], index)
	signal_menu.text = "Select signals…"
	signal_menu.disabled = false
	_queue_save()


func _on_screen_signal_toggled(id: int, node_name: StringName) -> void:
	if not _screen_nodes.has(node_name):
		return
	var data: Dictionary = _screen_nodes[node_name]
	var signal_menu := data["signal_menu"] as MenuButton
	var popup := signal_menu.get_popup()
	var item_index := popup.get_item_index(id)
	if item_index < 0:
		return
	popup.set_item_checked(item_index, not popup.is_item_checked(item_index))
	_rebuild_screen_signal_ports(node_name)
	_queue_save()


func _rebuild_screen_signal_ports(node_name: StringName) -> void:
	if not _screen_nodes.has(node_name):
		return
	var saved_connections := _get_screen_connections_by_signal(node_name)
	_disconnect_connections_from_node(node_name)
	_clear_screen_signal_rows(node_name)

	var data: Dictionary = _screen_nodes[node_name]
	var screen_node := data["node"] as GraphNode
	var signal_menu := data["signal_menu"] as MenuButton
	var popup := signal_menu.get_popup()
	var rows: Array = data["signal_rows"]
	var selected_signals: Array = data["selected_signals"]

	for index in popup.item_count:
		if not popup.is_item_checked(index):
			continue
		var signal_name := popup.get_item_text(index)
		selected_signals.append(signal_name)

		var row := HBoxContainer.new()
		row.custom_minimum_size.y = SIGNAL_ROW_HEIGHT
		var label := Label.new()
		label.text = signal_name
		label.tooltip_text = signal_name
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		screen_node.add_child(row)
		rows.append(row)

		var slot_index := screen_node.get_child_count() - 1
		screen_node.set_slot(slot_index, false, PORT_TYPE, Color.WHITE, true, PORT_TYPE, Color("65c8ff"))

	var count := selected_signals.size()
	signal_menu.text = "Select signals…" if count == 0 else "Selected: %d" % count
	screen_node.custom_minimum_size.y = START_BASE_HEIGHT + SIGNAL_ROW_HEIGHT * count
	screen_node.reset_size.call_deferred()

	for saved_connection: Dictionary in saved_connections:
		var output_port := selected_signals.find(saved_connection["signal"])
		if output_port >= 0:
			_graph.connect_node(
				node_name,
				output_port,
				saved_connection["to_node"],
				int(saved_connection["to_port"]),
				true
			)


func _clear_screen_signal_rows(node_name: StringName) -> void:
	if not _screen_nodes.has(node_name):
		return
	var data: Dictionary = _screen_nodes[node_name]
	var screen_node := data["node"] as GraphNode
	var rows: Array = data["signal_rows"]
	var selected_signals: Array = data["selected_signals"]
	selected_signals.clear()
	for row: Control in rows:
		screen_node.remove_child(row)
		row.queue_free()
	rows.clear()
	screen_node.custom_minimum_size.y = START_BASE_HEIGHT
	screen_node.reset_size.call_deferred()


func _set_screen_signal_menu_empty(node_name: StringName, text: String) -> void:
	if not _screen_nodes.has(node_name):
		return
	var data: Dictionary = _screen_nodes[node_name]
	var signal_menu := data["signal_menu"] as MenuButton
	signal_menu.get_popup().clear()
	signal_menu.text = text
	signal_menu.disabled = true


func _get_screen_connections_by_signal(node_name: StringName) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not _screen_nodes.has(node_name):
		return result
	var data: Dictionary = _screen_nodes[node_name]
	var selected_signals: Array = data["selected_signals"]
	for connection: Dictionary in _graph.get_connection_list():
		if StringName(connection.get("from_node", &"")) != node_name:
			continue
		var output_port := int(connection.get("from_port", -1))
		if output_port >= 0 and output_port < selected_signals.size():
			result.append({
				"signal": selected_signals[output_port],
				"to_node": connection.get("to_node"),
				"to_port": connection.get("to_port"),
			})
	return result


func _disconnect_connections_from_node(node_name: StringName) -> void:
	for connection: Dictionary in _graph.get_connection_list():
		if StringName(connection.get("from_node", &"")) == node_name:
			_graph.disconnect_node(
				connection.get("from_node"),
				int(connection.get("from_port", 0)),
				connection.get("to_node"),
				int(connection.get("to_port", 0))
			)


func _disconnect_output_connections(from_node: StringName, from_port: int) -> void:
	for connection: Dictionary in _graph.get_connection_list():
		if (
			StringName(connection.get("from_node", &"")) == from_node
			and int(connection.get("from_port", -1)) == from_port
		):
			_graph.disconnect_node(
				connection.get("from_node"),
				int(connection.get("from_port", 0)),
				connection.get("to_node"),
				int(connection.get("to_port", 0))
			)


func _disconnect_start_connections() -> void:
	for connection: Dictionary in _graph.get_connection_list():
		if StringName(connection.get("from_node", &"")) == START_NODE_NAME:
			_graph.disconnect_node(
				connection.get("from_node"),
				int(connection.get("from_port", 0)),
				connection.get("to_node"),
				int(connection.get("to_port", 0))
			)


func _reset_layout() -> void:
	_start_node.position_offset = Vector2(100.0, 150.0)
	_end_node.position_offset = Vector2(650.0, 190.0)
	_graph.scroll_offset = Vector2.ZERO
	_saved_scroll_offset = Vector2.ZERO
	_queue_save()


func _on_scroll_offset_changed(offset: Vector2) -> void:
	if not _track_scroll_changes:
		return
	_saved_scroll_offset = offset
	_queue_save()


func set_plugin_visible(visible: bool) -> void:
	if not visible or not is_instance_valid(_graph):
		_track_scroll_changes = false
		return
	_apply_saved_scroll.call_deferred()


func _apply_saved_scroll() -> void:
	_track_scroll_changes = false
	_graph.scroll_offset = _saved_scroll_offset
	await get_tree().process_frame
	_graph.scroll_offset = _saved_scroll_offset
	_track_scroll_changes = true


func _queue_save() -> void:
	if _is_loading or not is_instance_valid(_save_timer):
		return
	_save_timer.start()


func save_graph() -> void:
	if _is_loading or not is_instance_valid(_graph):
		return

	var start_scene_path := ""
	var start_scene := _scene_picker.edited_resource as PackedScene
	if start_scene != null:
		start_scene_path = start_scene.resource_path

	var saved_nodes: Array[Dictionary] = []
	var node_names: Array = _screen_nodes.keys()
	node_names.sort()
	for node_name: StringName in node_names:
		var node_data: Dictionary = _screen_nodes[node_name]
		var screen_node := node_data["node"] as GraphNode
		var scene_picker := node_data["scene_picker"] as EditorResourcePicker
		var packed_scene := scene_picker.edited_resource as PackedScene
		var scene_path := packed_scene.resource_path if packed_scene != null else ""
		var selected_signals: Array = node_data["selected_signals"]
		saved_nodes.append({
			"name": String(node_name),
			"position": [screen_node.position_offset.x, screen_node.position_offset.y],
			"scene": scene_path,
			"signals": selected_signals.duplicate(),
		})

	var saved_connections: Array[Dictionary] = []
	for connection: Dictionary in _graph.get_connection_list():
		saved_connections.append({
			"from_node": String(connection.get("from_node", &"")),
			"from_port": int(connection.get("from_port", 0)),
			"to_node": String(connection.get("to_node", &"")),
			"to_port": int(connection.get("to_port", 0)),
		})

	var graph_data := {
		"version": 1,
		"start": {
			"position": [_start_node.position_offset.x, _start_node.position_offset.y],
			"scene": start_scene_path,
			"signals": _selected_signals.duplicate(),
		},
		"end": {
			"position": [_end_node.position_offset.x, _end_node.position_offset.y],
		},
		"nodes": saved_nodes,
		"connections": saved_connections,
		"scroll_offset": [_saved_scroll_offset.x, _saved_scroll_offset.y],
	}

	var file := FileAccess.open(GRAPH_DATA_PATH, FileAccess.WRITE)
	if file == null:
		push_error("ScreenManager: cannot write %s (error %d)." % [GRAPH_DATA_PATH, FileAccess.get_open_error()])
		return
	file.store_string(JSON.stringify(graph_data, "\t"))


func _load_graph() -> void:
	if not FileAccess.file_exists(GRAPH_DATA_PATH):
		_queue_save()
		return

	var file := FileAccess.open(GRAPH_DATA_PATH, FileAccess.READ)
	if file == null:
		push_error("ScreenManager: cannot read %s (error %d)." % [GRAPH_DATA_PATH, FileAccess.get_open_error()])
		return
	var parsed = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("ScreenManager: %s contains invalid JSON data." % GRAPH_DATA_PATH)
		return

	_is_loading = true
	var graph_data: Dictionary = parsed
	var start_data: Dictionary = graph_data.get("start", {})
	var end_data: Dictionary = graph_data.get("end", {})
	_start_node.position_offset = _vector_from_json(start_data.get("position"), _start_node.position_offset)
	_end_node.position_offset = _vector_from_json(end_data.get("position"), _end_node.position_offset)

	var start_scene_path := String(start_data.get("scene", ""))
	if not start_scene_path.is_empty():
		var start_scene := load(start_scene_path) as PackedScene
		if start_scene != null:
			_scene_picker.edited_resource = start_scene
			_on_scene_changed(start_scene)
			_check_menu_signals(_signal_menu, start_data.get("signals", []))
			_rebuild_signal_ports()

	var saved_nodes: Array = graph_data.get("nodes", [])
	for saved_node_value in saved_nodes:
		if typeof(saved_node_value) != TYPE_DICTIONARY:
			continue
		var saved_node: Dictionary = saved_node_value
		var node_name := StringName(String(saved_node.get("name", "")))
		if node_name.is_empty():
			continue
		var node_position := _vector_from_json(saved_node.get("position"), Vector2(300.0, 300.0))
		_create_screen_node(node_position, node_name)

		var scene_path := String(saved_node.get("scene", ""))
		if scene_path.is_empty():
			continue
		var packed_scene := load(scene_path) as PackedScene
		if packed_scene == null:
			continue
		var node_data: Dictionary = _screen_nodes[node_name]
		var scene_picker := node_data["scene_picker"] as EditorResourcePicker
		var signal_menu := node_data["signal_menu"] as MenuButton
		scene_picker.edited_resource = packed_scene
		_on_screen_scene_changed(packed_scene, node_name)
		_check_menu_signals(signal_menu, saved_node.get("signals", []))
		_rebuild_screen_signal_ports(node_name)

	var saved_connections: Array = graph_data.get("connections", [])
	for connection_value in saved_connections:
		if typeof(connection_value) != TYPE_DICTIONARY:
			continue
		var connection: Dictionary = connection_value
		var from_node := StringName(String(connection.get("from_node", "")))
		var from_port := int(connection.get("from_port", -1))
		var to_node := StringName(String(connection.get("to_node", "")))
		var to_port := int(connection.get("to_port", -1))
		if _can_restore_connection(from_node, from_port, to_node, to_port):
			_graph.connect_node(from_node, from_port, to_node, to_port, true)

	_saved_scroll_offset = _vector_from_json(graph_data.get("scroll_offset"), Vector2.ZERO)
	_graph.scroll_offset = _saved_scroll_offset
	_is_loading = false


func _check_menu_signals(menu: MenuButton, saved_signals_value: Variant) -> void:
	if typeof(saved_signals_value) != TYPE_ARRAY:
		return
	var saved_signals: Array = saved_signals_value
	var popup := menu.get_popup()
	for index in popup.item_count:
		popup.set_item_checked(index, popup.get_item_text(index) in saved_signals)


func _can_restore_connection(from_node: StringName, from_port: int, to_node: StringName, to_port: int) -> bool:
	var from_graph_node := _graph.get_node_or_null(NodePath(String(from_node))) as GraphNode
	var to_graph_node := _graph.get_node_or_null(NodePath(String(to_node))) as GraphNode
	if from_graph_node == null or to_graph_node == null:
		return false
	return from_port >= 0 and to_port >= 0


func _vector_from_json(value: Variant, fallback: Vector2) -> Vector2:
	if typeof(value) != TYPE_ARRAY or value.size() < 2:
		return fallback
	return Vector2(float(value[0]), float(value[1]))
