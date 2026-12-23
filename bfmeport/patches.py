"""Small changes to OpenBFME's engine for phones. Its own files are left alone: the build compiles changed copies instead."""
from pathlib import Path

from .errors import BuildError
from .tools import OPENBFME, write_lf

# Godot has no application data folder on iOS and answers ".", which is inside the app, where nothing can be written: saved games,
# profiles and created heroes were lost. Use the app's Documents folder there.
DATA = "toNative(OS::get_singleton()->get_data_dir())"
PHONE_DATA = 'toNative(OS::get_singleton()->has_feature("ios") ? OS::get_singleton()->get_user_data_dir() : OS::get_singleton()->get_data_dir())'

IOS_SOUND = """#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif
#if defined(__APPLE__) && TARGET_OS_IPHONE
#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
#include <objc/message.h>
#include <objc/runtime.h>
namespace
{
bool g_leftApp = false;

void restartSound(void *)
{
	Class cls = objc_getClass("AVAudioSession");
	if (!cls) return;
	id session = ((id(*)(Class, SEL))objc_msgSend)(cls, sel_registerName("sharedInstance"));
	((BOOL(*)(id, SEL, BOOL, void *))objc_msgSend)(session, sel_registerName("setActive:error:"), YES, nullptr);
	for (int type : { 1, 0 }) // AVAudioSessionInterruptionTypeBegan, then Ended: Godot stops the sound and starts it
	{
		CFNumberRef number = CFNumberCreate(nullptr, kCFNumberIntType, &type);
		const void *keys[] = { CFSTR("AVAudioSessionInterruptionTypeKey") }, *values[] = { number };
		CFDictionaryRef info = CFDictionaryCreate(nullptr, keys, values, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
		CFNotificationCenterPostNotification(CFNotificationCenterGetLocalCenter(), CFSTR("AVAudioSessionInterruptionNotification"), (const void *)session, info, true);
		CFRelease(info);
		CFRelease(number);
	}
}

void appChanged(CFNotificationCenterRef, void *active, CFNotificationName, const void *, CFDictionaryRef)
{
	if (!active)
		g_leftApp = true;
	else if (g_leftApp)
	{
		g_leftApp = false;
		dispatch_after_f(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC), dispatch_get_main_queue(), nullptr, restartSound);
	}
}

struct WatchApp
{
	WatchApp()
	{
		CFNotificationCenterRef c = CFNotificationCenterGetLocalCenter();
		CFNotificationCenterAddObserver(c, &g_leftApp, [](CFNotificationCenterRef n, void *, CFNotificationName m, const void *o, CFDictionaryRef i) { appChanged(n, nullptr, m, o, i); },
		                                CFSTR("UIApplicationWillResignActiveNotification"), nullptr, CFNotificationSuspensionBehaviorDeliverImmediately);
		CFNotificationCenterAddObserver(c, this, appChanged, CFSTR("UIApplicationDidBecomeActiveNotification"), nullptr, CFNotificationSuspensionBehaviorDeliverImmediately);
	}
} g_watchApp;
} // namespace
#endif
"""

# iCloud, for saved games shared between the player's iPhone and iPad (phone/cloud_saves.gd). Only an app signed by a paid
# developer account can have an iCloud container: without one, no folder is answered and the phone shares nothing.
IOS_CLOUD = """#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif
#if !defined(_WIN32)
#include <utime.h>
#endif
#if defined(__APPLE__) && TARGET_OS_IPHONE
#include <objc/message.h>
#include <objc/runtime.h>
extern "C" void *objc_autoreleasePoolPush(void);
extern "C" void objc_autoreleasePoolPop(void *);
#endif
namespace
{
#if defined(__APPLE__) && TARGET_OS_IPHONE
id phoneFiles()
{
	return ((id(*)(Class, SEL))objc_msgSend)(objc_getClass("NSFileManager"), sel_registerName("defaultManager"));
}
#endif

// the app's iCloud container, or "": may wait for iCloud, so call it away from the main thread
godot::String phoneCloudFolder()
{
	godot::String out;
#if defined(__APPLE__) && TARGET_OS_IPHONE
	void *pool = objc_autoreleasePoolPush();
	id url = ((id(*)(id, SEL, id))objc_msgSend)(phoneFiles(), sel_registerName("URLForUbiquityContainerIdentifier:"), nullptr);
	if (url)
	{
		id path = ((id(*)(id, SEL))objc_msgSend)(url, sel_registerName("path"));
		const char *text = path ? ((const char *(*)(id, SEL))objc_msgSend)(path, sel_registerName("UTF8String")) : nullptr;
		if (text)
			out = godot::String::utf8(text);
	}
	objc_autoreleasePoolPop(pool);
#endif
	return out;
}

// ask iCloud to bring a file it has only named to this device
bool phoneCloudFetch(const godot::String &path)
{
	bool ok = false;
#if defined(__APPLE__) && TARGET_OS_IPHONE
	void *pool = objc_autoreleasePoolPush();
	const godot::CharString name = path.utf8();
	id text = ((id(*)(Class, SEL, const char *))objc_msgSend)(objc_getClass("NSString"), sel_registerName("stringWithUTF8String:"), name.get_data());
	id url = ((id(*)(Class, SEL, id))objc_msgSend)(objc_getClass("NSURL"), sel_registerName("fileURLWithPath:"), text);
	ok = ((BOOL(*)(id, SEL, id, id *))objc_msgSend)(phoneFiles(), sel_registerName("startDownloadingUbiquitousItemAtURL:error:"), url, nullptr);
	objc_autoreleasePoolPop(pool);
#endif
	return ok;
}

// give a copied save the time it was saved, so that the saved games list and the check before resuming (phone/left_off.gd)
// see when it was made, not when it reached this device
bool phoneSetModified(const godot::String &path, int64_t unixTime)
{
#if defined(_WIN32)
	return false;
#else
	const godot::CharString name = path.utf8();
	struct utimbuf times{ (time_t)unixTime, (time_t)unixTime };
	return utime(name.get_data(), &times) == 0;
#endif
}
} // namespace
"""
# The converter packs each video once, for both games, outside the game folders (BFME_VIDEOS).
PATCHES = {
    "GameClient/VideoPlayer.cpp": [
        ('	gameDir("Data\\\\Movies\\\\");\n',
         '	gameDir("Data\\\\Movies\\\\");\n	if (const char *videos = std::getenv("BFME_VIDEOS"); videos && *videos)\n		dirs.push_back({ videos, "" });\n'),
        ("#include <cstddef>\n", "#include <cstddef>\n#include <cstdlib>\n"),
    ],
    "GodotDevice/GodotAptPlayer.cpp": [
        (f"toNative(rotwkInstall), {DATA}", f"toNative(rotwkInstall), {PHONE_DATA}"),
        ('#include "GameClient/UserDataFolder.h"\n', '#include "GameClient/UserDataFolder.h"\n' + IOS_CLOUD),
        ('	ClassDB::bind_method(D_METHOD("create_a_hero_save_folder", "rotwk_install"), &AptMenuPlayer::create_a_hero_save_folder); // lane CAH-2\n',
         '	ClassDB::bind_method(D_METHOD("create_a_hero_save_folder", "rotwk_install"), &AptMenuPlayer::create_a_hero_save_folder); // lane CAH-2\n'
         '	ClassDB::bind_static_method("AptMenuPlayer", D_METHOD("phone_cloud_folder"), &phoneCloudFolder);\n'
         '	ClassDB::bind_static_method("AptMenuPlayer", D_METHOD("phone_cloud_fetch", "path"), &phoneCloudFetch);\n'
         '	ClassDB::bind_static_method("AptMenuPlayer", D_METHOD("phone_set_modified", "path", "unix_time"), &phoneSetModified);\n'),
    ],
    "GodotDevice/GodotRetailFileSystem.cpp": [
        (f"userDataFolderOfInstall(rotwkRoot, {DATA}", f"userDataFolderOfInstall(rotwkRoot, {PHONE_DATA}"),
        (f"userDataFolder({DATA}", f"userDataFolder({PHONE_DATA}"),
    ],
    # The large buttons follow the ring and the stance choices every frame. Both functions only read what is drawn, which the
    # game's logic thread does not touch, so they need not wait for it.
    "GodotDevice/GodotInGameHud.cpp": [
        ("	waitLogic(d.get());\n	return d->hud6 ? d->hud6->state() : Dictionary();\n", "	return d->hud6 ? d->hud6->state() : Dictionary();\n"),
        ("::find_button_window(const String &path) const\n{\n	waitLogic(d.get());\n", "::find_button_window(const String &path) const\n{\n"),
    ],
    # After a phone call or another app, Godot starts the sound again before iOS allows it, and does not try again. Godot does
    # listen for the end of an interruption: once the app is active, tell it of one.
    "GodotDevice/GodotGameAudio.cpp": [("#include <cstring>\n", "#include <cstring>\n" + IOS_SOUND)],
    # Carts, riders and great birds lean with the ground. That is worked out from the pose's matrix, but on level ground the pose
    # only carries an angle and the matrix says "facing east": they were all drawn that way, whichever way they went.
    "GameClient/DrawablePhysics.cpp": [(
        "void Drawable::applyPhysicsXform(const ObjectSnapshot &rec, const RenderInterpolation::Pose &pose)\n{\n",
        "void Drawable::applyPhysicsXform(const ObjectSnapshot &rec, const RenderInterpolation::Pose &given)\n{\n"
        "	RenderInterpolation::Pose pose = given;\n"
        "	if (pose.zRotation)\n	{\n"
        "		const float c = std::cos(pose.angle), s = std::sin(pose.angle);\n"
        "		const float turned[9] = { c, -s, 0, s, c, 0, 0, 0, 1 };\n"
        "		std::memcpy(pose.basis, turned, sizeof(pose.basis));\n	}\n",
    )],
    # With something selected, a tap on one of your own units or buildings that would only walk there, or only move a rally
    # point, selects it instead. A PC has a second mouse button for that. Repairing, entering and so on still work.
    "GameClient/MessageStream/SelectionXlat.cpp": [(
        "				return evaluates(newMine);\n",
        "				const int order = m_commands.evaluateContextCommand(newMine, newMine->getPosition(), EvaluateType::EvaluateOnly);\n"
        "				return order != 0 && order != MSG_DO_MOVETO && order != MSG_SET_RALLY_POINT;\n",
    )],
    # A saved battle is loaded into a fresh copy of its map, whose first frame starts the mission's opening cutscene: no
    # input, letterbox bars. The save's own state then replaces that frame, but the cutscene's requests were still queued
    # and reached the screen afterwards, leaving a battle with no buttons and no control. Drop them with the frame.
    "GodotDevice/GodotGameWorldSave.cpp": [(
        '	report["stops"] = stops;\n',
        '	report["stops"] = stops;\n'
        "	if (m_saveLoad->mode() == CommandLogLoad::Mode::Snapshot)\n	{\n"
        "		m_game->takeScriptRequests();\n"
        "		m_pendingScriptRequests.clear();\n"
        "		m_pendingScriptAudio.clear();\n"
        "		m_untakenScriptRequests = Array();\n"
        "		m_scriptView.reset();\n	}\n",
    )],
    # Some walk-on bridges name walkway meshes their model does not have (the Blue Mountains bridge: WallBoundsMesh P1 and
    # RampMesh1/2 R1/R2, while BMBridge.w3d holds only the bridge and its cliffs). OpenBFME then saw a solid block and no unit
    # would set foot on it. In that case the bridge's own geometry box becomes its walkway: one ramp along its length whose
    # ends meet the ground, nearly flat at the top of the box. Only for a piece that names both ramps, a crossing: castle
    # tower upgrades, the Moria door and some wall ends also name a missing wall top, and they must stay solid.
    "GameClient/DrawableWallMeshes.cpp": [(
        '#include "GameLogic/Object/PristinePose.h"\n',
        '#include "GameLogic/Object/PristinePose.h"\n#include "GameLogic/Object/ObjectGeometry.h"\n',
    ), ("#include <algorithm>\n", "#include <algorithm>\n#include <set>\n#include <string>\n"
        "std::set<std::string> &bfmeportWalkways() { static std::set<std::string> names; return names; }\n"
        "bool bfmeportIsWalkway(const std::string &name) { return bfmeportWalkways().count(name) != 0; }\n"), (
        "		return !out.walls.empty() || !out.ramps.empty() || !out.raised.empty();\n",
        "		if (out.walls.empty() && out.ramps.empty() && out.raised.empty() && !data->m_wallBoundsMesh.empty() && !data->m_rampMesh1.empty() && !data->m_rampMesh2.empty() && reportMissing)\n"
        "		{\n"
        "			std::vector<ObjectGeometry::Shape> shapes;\n"
        "			try { shapes = ObjectGeometry::shapesOf(tt); } catch (const std::exception &) {}\n"
        "			if (!shapes.empty() && shapes[0].type == ObjectGeometry::SHAPE_BOX)\n"
        "			{\n"
        "				const ObjectGeometry::Shape &b = shapes[0];\n"
        "				const float top = b.offsetZ + b.height, x0 = b.offsetX - b.majorRadius, x1 = b.offsetX + b.majorRadius;\n"
        "				const float y0 = b.offsetY - b.minorRadius, y1 = b.offsetY + b.minorRadius;\n"
        "				const Coord3D p00{ x0, y0, top - 0.5f }, p01{ x0, y1, top - 0.5f }, p10{ x1, y0, top }, p11{ x1, y1, top };\n"
        "				PathfindWallTriangle t1, t2;\n"
        "				t1.v[0] = p00; t1.v[1] = p10; t1.v[2] = p11;\n"
        "				t2.v[0] = p00; t2.v[1] = p11; t2.v[2] = p01;\n"
        "				out.ramps.push_back({ t1, t2 });\n"
        "				bfmeportWalkways().insert(tt.getName());\n"
        "			}\n"
        "		}\n"
        "		return !out.walls.empty() || !out.ramps.empty() || !out.raised.empty();\n",
    )],
    # A save holds the pathfinding grid as it was. One made before the bridge fix above keeps such a bridge blocked, so after a
    # load those bridges are taken off the grid and put back, which builds their walkway.
    "GameClient/LiveGame.cpp": [(
        '#include "GameLogic/Object/Object.h"\n',
        '#include "GameLogic/Object/Object.h"\n#include "GameLogic/AI/AIWorld.h"\n#include "Common/Thing/ThingTemplate.h"\n'
        'bool bfmeportIsWalkway(const std::string &name);\n',
    ), (
        "\tstd::string undo;\n",
        "\tif (ok && m_logic->aiWorld())\n\t{\n"
        "\t\tfor (Object *o = m_logic->getFirstObject(); o; o = o->getNextObject())\n\t\t{\n"
        "\t\t\tconst ThingTemplate *tt = o->getTemplate();\n"
        "\t\t\tif (tt && bfmeportIsWalkway(tt->getFinalOverride()->getName()))\n\t\t\t{\n"
        "\t\t\t\tm_logic->aiWorld()->removeObjectFromPathfindMap(*o);\n"
        "\t\t\t\tm_logic->aiWorld()->addObjectToPathfindMap(*o);\n\t\t\t}\n\t\t}\n\t}\n"
        "\tstd::string undo;\n",
    )],
    # A porter delivers the first upgrade on its own mask and then fades away. Units of a computer player also carry the
    # hidden difficulty bonus (Upgrade_MediumAISinglePlayer and the like), so the two builders the Blue Mountains mission
    # hands over from its allied player took that bonus to the nearest heroes and vanished, leaving no builder for the
    # cave. The difficulty bonuses are not something a porter carries.
    "GameLogic/Module/GiveUpgradeUpdate.cpp": [(
        "		if (t && mask.test(t->getMaskBit())) return t; // RW 0x66F468\n",
        "		if (t && mask.test(t->getMaskBit()))\n		{\n"
        "			const std::string &n = t->getUpgradeName();\n"
        "			const bool bonus = n.size() > 13 && (n.compare(n.size() - 14, 14, \"AISinglePlayer\") == 0 || n.compare(n.size() - 13, 13, \"AIMultiPlayer\") == 0);\n"
        "			if (!bonus) return t; // RW 0x66F468\n		}\n",
    )],
    # The ring of buttons over a building takes its width from the screen's width and its height from the height, for a 4:3
    # screen; on a wide one the buttons come out flat. Keep the width and make them round. The ring also stays on the screen:
    # a fortress's menus are so large that their top buttons, Back among them, were beyond its edge.
    "GameClient/ControlBarRadialMenu.cpp": [(
        "	m_h = (int)((float)displayH * kButtonHeightScale);\n",
        "	m_h = (int)((float)displayH * kButtonHeightScale);\n	m_h = m_h > m_w ? m_h : m_w;\n",
    ), (
        "	m_layout.updateCenter(cx, cy);\n	m_layout.update(displayW, displayH);\n",
        "	m_layout.update(displayW, displayH);\n"
        "	if (cx >= 0 && cy >= 0)\n	{\n"
        "		const int mx = m_layout.radius() + m_layout.buttonW() / 2 + 2, my = m_layout.radius() + m_layout.buttonH() / 2 + 2;\n"
        "		if (displayW > 2 * mx)\n			cx = cx < mx ? mx : cx > displayW - mx ? displayW - mx : cx;\n"
        "		if (displayH > 2 * my)\n			cy = cy < my ? my : cy > displayH - my ? displayH - my : cy;\n	}\n"
        "	m_layout.updateCenter(cx, cy);\n",
    )],
}

SWAP = """# Written by bfmeport/patches.py: compile the changed copies in place of these files.
function(bfmeport_swap)
  foreach(name @NAMES@)
    set(found FALSE)
    foreach(target openbfme_core openbfme)
      get_target_property(files ${target} SOURCES)
      set(out "")
      foreach(f ${files})
        if(f MATCHES "(^|/)src/${name}$")
          list(APPEND out "@FOLDER@/${name}")
          set(found TRUE)
        else()
          list(APPEND out "${f}")
        endif()
      endforeach()
      set_property(TARGET ${target} PROPERTY SOURCES ${out})
    endforeach()
    if(NOT found)
      message(FATAL_ERROR "OpenBFME changed: ${name} is not in its build")
    endif()
  endforeach()
  if(CMAKE_SYSTEM_NAME STREQUAL "iOS")
    target_link_libraries(openbfme PRIVATE "-framework CoreFoundation" objc)
  endif()
endfunction()
cmake_language(DEFER DIRECTORY "${CMAKE_SOURCE_DIR}" CALL bfmeport_swap)
"""


def patched(name: str, text: str) -> str:
    for old, new in PATCHES[name]:
        if text.count(old) != 1:
            raise BuildError(f"OpenBFME changed: {name} no longer has {old.strip()!r} once")
        text = text.replace(old, new)
    return text


def write_patches(folder: Path) -> list[str]:
    """Write the changed copies; returns the CMake option that uses them."""
    for name in PATCHES:
        text = patched(name, (OPENBFME / "engine/src" / name).read_text(encoding="utf-8"))
        file = folder / name
        if not file.exists() or file.read_text(encoding="utf-8") != text:    # keep the date, so nothing is rebuilt for nothing
            file.parent.mkdir(parents=True, exist_ok=True)
            write_lf(file, text)
    swap = folder / "swap.cmake"
    write_lf(swap, SWAP.replace("@NAMES@", " ".join(PATCHES)).replace("@FOLDER@", folder.as_posix()))
    return [f"-DCMAKE_PROJECT_OpenBFME_INCLUDE={swap.as_posix()}"]
