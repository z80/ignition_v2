class_name PermanentName
extends RefCounted
## Names of parts, bodies, missions and technologies, such as [code]tank_2m_3m[/code].
## Saves, prices and technologies refer to them, so a name never changes once it was released.
## What the player reads is a separate, translatable text.


static func is_valid(text: String) -> bool:
	return text.is_valid_ascii_identifier() and text == text.to_lower()


## Returns the problems in a list of names.
static func check_all(names: Array) -> PackedStringArray:
	var problems := PackedStringArray()
	var seen := {}
	for entry in names:
		var text := String(entry)
		if not is_valid(text):
			problems.append("'%s' is not a permanent name: use only a-z, 0-9 and _." % text)
		elif seen.has(text):
			problems.append("'%s' is used twice." % text)
		seen[text] = true
	return problems
