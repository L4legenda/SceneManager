extends Node

const GRAPH_DATA_PATH := "res://screen_manager_graph.json"

signal transition_started(from_scene: String, to_scene: String)
signal transition_finished(scene: String)
signal transition_failed(scene: String, error: Error)

@export_range(0.0, 5.0, 0.05) var default_fade_duration := 0.25
@export var fade_color := Color.BLACK

var is_transitioning := false
var _history: Array[String] = []
var _overlay: ColorRect
var _routes: Dictionary = {}
var _bound_scene: Node
var _bound_signals: Array[Dictionary] = []
var _route_transition_pending := false


func _ready() -> void:
	_create_overlay()
	reload_routes()
	get_tree().scene_changed.connect(_on_scene_changed)
	_bind_to_current_scene.call_deferred()


func reload_routes() -> void:
	_routes.clear()
	if not FileAccess.file_exists(GRAPH_DATA_PATH):
		push_warning("ScreenManager: graph data was not found at %s." % GRAPH_DATA_PATH)
		return

	var file := FileAccess.open(GRAPH_DATA_PATH, FileAccess.READ)
	if file == null:
		push_error("ScreenManager: cannot read %s (error %d)." % [GRAPH_DATA_PATH, FileAccess.get_open_error()])
		return
	var parsed = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("ScreenManager: %s contains invalid JSON data." % GRAPH_DATA_PATH)
		return

	var graph_data: Dictionary = parsed
	var graph_nodes: Dictionary = {}
	var start_data: Dictionary = graph_data.get("start", {})
	graph_nodes["Start"] = {
		"scene": String(start_data.get("scene", "")),
		"signals": start_data.get("signals", []),
	}
	graph_nodes["End"] = {
		"scene": "",
		"signals": [],
	}

	var saved_nodes: Array = graph_data.get("nodes", [])
	for saved_node_value in saved_nodes:
		if typeof(saved_node_value) != TYPE_DICTIONARY:
			continue
		var saved_node: Dictionary = saved_node_value
		var node_name := String(saved_node.get("name", ""))
		if node_name.is_empty():
			continue
		graph_nodes[node_name] = {
			"scene": String(saved_node.get("scene", "")),
			"signals": saved_node.get("signals", []),
		}

	var connections: Array = graph_data.get("connections", [])
	for connection_value in connections:
		if typeof(connection_value) != TYPE_DICTIONARY:
			continue
		var connection: Dictionary = connection_value
		var from_node := String(connection.get("from_node", ""))
		var to_node := String(connection.get("to_node", ""))
		if not graph_nodes.has(from_node) or not graph_nodes.has(to_node):
			continue

		var from_data: Dictionary = graph_nodes[from_node]
		var to_data: Dictionary = graph_nodes[to_node]
		var source_scene := String(from_data.get("scene", ""))
		var signals: Array = from_data.get("signals", [])
		var from_port := int(connection.get("from_port", -1))
		if source_scene.is_empty():
			continue
		if from_port < 0 or from_port >= signals.size():
			continue

		var signal_name := String(signals[from_port])
		if signal_name.is_empty():
			continue
		if not _routes.has(source_scene):
			_routes[source_scene] = {}
		var scene_routes: Dictionary = _routes[source_scene]
		if to_node == "End":
			scene_routes[signal_name] = {"action": "quit"}
		else:
			var target_scene := String(to_data.get("scene", ""))
			if target_scene.is_empty():
				continue
			scene_routes[signal_name] = {"action": "scene", "scene": target_scene}

	_bind_to_current_scene()


func _on_scene_changed() -> void:
	_bind_to_current_scene()


func _bind_to_current_scene() -> void:
	_disconnect_bound_signals()
	var current_scene := get_tree().current_scene
	if current_scene == null:
		return
	_bound_scene = current_scene

	var scene_path := current_scene.scene_file_path
	if not _routes.has(scene_path):
		return
	var scene_routes: Dictionary = _routes[scene_path]
	var signal_arguments: Dictionary = {}
	for signal_info: Dictionary in current_scene.get_signal_list():
		var signal_name := String(signal_info.get("name", ""))
		var arguments: Array = signal_info.get("args", [])
		signal_arguments[signal_name] = arguments.size()

	for signal_name_value in scene_routes:
		var signal_name := StringName(String(signal_name_value))
		if not current_scene.has_signal(signal_name):
			push_warning("ScreenManager: scene %s does not have signal '%s'." % [scene_path, signal_name])
			continue
		var route: Dictionary = scene_routes[signal_name_value]
		var argument_count := int(signal_arguments.get(String(signal_name), 0))
		var callback := Callable(self, "_on_route_signal").bind(
			current_scene.get_instance_id(), route
		)
		if argument_count > 0:
			callback = callback.unbind(argument_count)
		current_scene.connect(signal_name, callback)
		_bound_signals.append({"signal": signal_name, "callback": callback})


func _disconnect_bound_signals() -> void:
	if is_instance_valid(_bound_scene):
		for binding: Dictionary in _bound_signals:
			var signal_name: StringName = binding["signal"]
			var callback: Callable = binding["callback"]
			if _bound_scene.is_connected(signal_name, callback):
				_bound_scene.disconnect(signal_name, callback)
	_bound_signals.clear()
	_bound_scene = null


func _on_route_signal(scene_instance_id: int, route: Dictionary) -> void:
	var current_scene := get_tree().current_scene
	if current_scene == null or current_scene.get_instance_id() != scene_instance_id:
		return
	if _route_transition_pending or is_transitioning:
		return
	_route_transition_pending = true
	if String(route.get("action", "")) == "quit":
		_quit_from_route.call_deferred()
		return
	var target_scene := String(route.get("scene", ""))
	if target_scene.is_empty():
		_route_transition_pending = false
		return
	_run_route_transition.call_deferred(target_scene)


func _quit_from_route() -> void:
	get_tree().quit()


func _run_route_transition(target_scene: String) -> void:
	var error := await change_screen(target_scene)
	_route_transition_pending = false
	if error != OK:
		push_warning("ScreenManager: automatic transition to %s failed (error %d)." % [target_scene, error])


func change_screen(scene_path: String, duration := -1.0, remember_current := true) -> Error:
	if is_transitioning:
		return ERR_BUSY
	if scene_path.is_empty() or not ResourceLoader.exists(scene_path, "PackedScene"):
		transition_failed.emit(scene_path, ERR_FILE_NOT_FOUND)
		return ERR_FILE_NOT_FOUND

	var current_path := get_current_screen_path()
	if remember_current and not current_path.is_empty() and current_path != scene_path:
		_history.push_back(current_path)

	var fade_duration: float = default_fade_duration if duration < 0.0 else duration
	is_transitioning = true
	transition_started.emit(current_path, scene_path)
	await _fade_to(1.0, fade_duration)

	var error := get_tree().change_scene_to_file(scene_path)
	if error != OK:
		await _fade_to(0.0, fade_duration)
		is_transitioning = false
		transition_failed.emit(scene_path, error)
		return error

	await get_tree().process_frame
	await _fade_to(0.0, fade_duration)
	is_transitioning = false
	transition_finished.emit(scene_path)
	return OK


func go_back(duration := -1.0) -> Error:
	if _history.is_empty():
		return ERR_DOES_NOT_EXIST
	var previous_scene := _history.pop_back()
	return await change_screen(previous_scene, duration, false)


func reload_screen(duration := -1.0) -> Error:
	var current_path := get_current_screen_path()
	if current_path.is_empty():
		return ERR_DOES_NOT_EXIST
	return await change_screen(current_path, duration, false)


func clear_history() -> void:
	_history.clear()


func get_current_screen_path() -> String:
	var current_scene := get_tree().current_scene
	return current_scene.scene_file_path if current_scene else ""


func _create_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 1000
	layer.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(layer)

	_overlay = ColorRect.new()
	_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_overlay.color = fade_color
	_overlay.modulate.a = 0.0
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_overlay)


func _fade_to(alpha: float, duration: float) -> void:
	_overlay.mouse_filter = Control.MOUSE_FILTER_STOP if alpha > 0.0 else Control.MOUSE_FILTER_IGNORE
	if duration <= 0.0:
		_overlay.modulate.a = alpha
		return
	var tween := create_tween()
	tween.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	tween.tween_property(_overlay, "modulate:a", alpha, duration)
	await tween.finished
	if alpha <= 0.0:
		_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
