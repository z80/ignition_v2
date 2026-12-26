#!/usr/bin/env python
"""Build of Ignition.

    uv run scons             the extension for the Godot editor (debug)
    uv run scons tests       only the tests of the simulation core; needs no Godot
    uv run scons target=template_release   the extension for exported games

Everything is built and tested by: uv run tools/check.py
"""
import os

EnsureSConsVersion(4, 10, 1)

only_core = bool(COMMAND_LINE_TARGETS) and set(COMMAND_LINE_TARGETS) <= {"tests"}
windows = os.name == "nt"


def core_environment():
    env = Environment(tools=["default"])
    if windows:
        env.Append(
            CXXFLAGS=["/std:c++17", "/EHsc", "/utf-8", "/W4", "/permissive-", "/O2", "/MD"],
            CPPDEFINES=["_USE_MATH_DEFINES", "NOMINMAX"],
        )
    else:
        env.Append(CXXFLAGS=["-std=c++17", "-Wall", "-Wextra", "-O2"])
    env.Append(CPPPATH=["#core/include"])
    return env


# --- Simulation core and its tests, without Godot
core_env = core_environment()
core_env.VariantDir("build/core", "core", duplicate=False)
test_env = core_env.Clone()
test_env.Append(CPPPATH=["#thirdparty/doctest"])
core_objects = core_env.Object(Glob("build/core/src/*.cpp"))
tests = test_env.Program("build/core_tests", core_objects + test_env.Object(Glob("build/core/tests/*.cpp")))
Alias("tests", tests)

# --- Extension for Godot
if not only_core:
    # Hot reload: the editor takes over a new build without a restart. godot-cpp reads this
    # option only from an environment that is handed over.
    release = ARGUMENTS.get("target", "template_debug") == "template_release"
    base = Environment(tools=["default"], PLATFORM="", use_hot_reload=not release)
    env = SConscript("thirdparty/godot-cpp/SConstruct", {"env": base, "api_version": "4.8"})
    env = env.Clone()
    env.Append(CPPPATH=["#core/include", "#extension/src"])
    if env.get("is_msvc", False):
        env.Append(CXXFLAGS=["/utf-8"])
    folder = "build/extension" + env["suffix"]
    env.VariantDir(folder + "/core", "core", duplicate=False)
    env.VariantDir(folder + "/extension", "extension", duplicate=False)
    sources = Glob(folder + "/core/src/*.cpp") + Glob(folder + "/extension/src/*.cpp")
    library = env.SharedLibrary(
        "game/addons/ignition/bin/libignition{}{}".format(env["suffix"], env["SHLIBSUFFIX"]),
        source=sources,
    )
    Default(library)
