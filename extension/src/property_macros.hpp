// Short forms for the many simple properties of definition resources.
#pragma once

// Declares a member with getter and setter; the setter announces the change.
#define IGN_PROPERTY(type, name, initial) \
private: \
	type name = initial; \
\
public: \
	type get_##name() const { return name; } \
	void set_##name(type value) { \
		if (name != value) { \
			name = value; \
			emit_changed(); \
		} \
	}

#define IGN_BIND(cls, variant, name, hint, hint_string) \
	ClassDB::bind_method(D_METHOD("get_" #name), &cls::get_##name); \
	ClassDB::bind_method(D_METHOD("set_" #name, "value"), &cls::set_##name); \
	ADD_PROPERTY(PropertyInfo(variant, #name, hint, hint_string), "set_" #name, "get_" #name)
