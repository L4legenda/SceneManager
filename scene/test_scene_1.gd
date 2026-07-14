extends Node3D


signal press_btn_1()



func _ready() -> void:
	await get_tree().create_timer(2).timeout
	press_btn_1.emit()
