class_name TestCase
extends RefCounted
## Base of all tests. Every method that starts with [code]test_[/code] is one test.

var failures := PackedStringArray()
var checks := 0
var tree: SceneTree


func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures.append(message)


func check_equal(actual: Variant, expected: Variant, message := "") -> void:
	check(actual == expected, "%s expected %s, got %s" % [message, expected, actual])


func check_near(actual: float, expected: float, tolerance: float, message := "") -> void:
	check(absf(actual - expected) <= tolerance, "%s expected %s +- %s, got %s" % [message, expected, tolerance, actual])


func before() -> void:
	pass


func after() -> void:
	pass
