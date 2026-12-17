// WeatherControl native part: lets the controller reach the mod's rows in the ESC menu.
//
// The ESC menu moves its controller highlight entirely in C++ (its own navigation, not the engine's focus), and
// Lua can't see or redirect it. This part watches two things and leaves every decision to the Lua mod:
//   - which menu item the highlight is on: the menu item's hover function (the highlight draws through it);
//   - every controller key: UGameViewportClient::RemapControllerInput (every controller key event passes there).
//     Auto Clear's native part detours that function's code, so it is hooked here through the viewport client
//     classes' vtables instead: our hook calls whatever the slot held, Auto Clear's detour included.
// Each press of a direction, A or B goes to the Lua function WC_PadKey(code, selected item address). When it returns
// true the key is ours: the event, and the rest of that press (repeats, release), is turned into a key nobody
// binds, so the menu doesn't act on it as well.
//
// While the controller is in the mod's rows (Lua says so with WCN_PadActive), a Windows mouse hook on the game
// window's thread reports the first mouse move or click to Lua (WC_PadMouse), so the mouse takes over at once, as
// it does for the menu's own items.
//
// Lua functions, registered into the WeatherControl Lua mod when it starts:
//   WCN_Ready()           -> bool    the hooks are in place
//   WCN_Status()          -> string  what was found, for the log
//   WCN_PadActive(bool)              the controller entered (true) or left (false) the mod's rows
//   WCN_TickActor(actor, dt, n) -> string   run one actor's own tick n times (the ESC menu stops the world's
//                                           ticking; a weather change only shows once the environment ticks)
// Calls into Lua (global functions of the WeatherControl mod, on the game thread):
//   WC_PadKey(code, item) -> bool   code 1 up, 2 down, 3 left, 4 right, 5 A, 6 B; item: the selected menu item or 0
//   WC_PadMouse()                   the mouse moved or clicked while the controller was in the mod's rows

#include <Mod/CppUserModBase.hpp>
#include <DynamicOutput/DynamicOutput.hpp>
#include <LuaMadeSimple/LuaMadeSimple.hpp>
#include <polyhook2/Detour/x64Detour.hpp>
#include <Unreal/UObject.hpp>
#include <Unreal/NameTypes.hpp>

#include <Windows.h>
#include <array>
#include <cstdint>
#include <cstring>
#include <cstdlib>
#include <memory>
#include <string>
#include <vector>

using namespace RC;

namespace
{
    // ---------------------------------------------------------------- pattern scanning

    struct Pattern
    {
        const char* name;
        const char* bytes; // "48 8B ?? ..."
    };

    // Game build of 2026-12-17. See FINDINGS.md.
    // The menu item's hover (UDMainMenuButtonUserWidget, the body behind OnHoveredButton/OnUnHoveredButton):
    // (item, bool hovered). It draws the highlight (grow, gold icon, label colour, sound).
    constexpr Pattern P_ItemHover{"ItemHover",
            "48 89 5C 24 08 57 48 81 EC 90 00 00 00 0F 29 B4 24 80 00 00 00 0F B6 DA 48 8B F9 E8 ?? ?? ?? ?? 84 DB 0F 84 ?? ?? ?? ?? "
            "8B 87 A0 03 00 00 33 DB 3B 87 CC 03 00 00"};
    // UGameViewportClient::RemapControllerInput(FInputKeyEventArgs&), from +0x10 in (its first bytes may be another
    // mod's detour): "48 89 5C 24 10 56 48 83 EC 20 48 8B F1 48 8B DA" then this.
    constexpr Pattern P_Remap{"RemapControllerInput",
            "48 8B 49 78 48 85 C9 74 5D 48 8B 89 B8 01 00 00 E8 ?? ?? ?? ?? 83 F8 01 7E 4C 48 8D 4B 10 E8"};
    constexpr size_t REMAP_PATTERN_OFFSET = 0x10;

    struct Text
    {
        uint8_t* begin{};
        uint8_t* end{};
    };

    auto main_text() -> Text
    {
        auto base = reinterpret_cast<uint8_t*>(GetModuleHandleW(nullptr));
        auto dos = reinterpret_cast<IMAGE_DOS_HEADER*>(base);
        auto nt = reinterpret_cast<IMAGE_NT_HEADERS64*>(base + dos->e_lfanew);
        auto sec = IMAGE_FIRST_SECTION(nt);
        for (WORD i = 0; i < nt->FileHeader.NumberOfSections; ++i, ++sec)
        {
            if (memcmp(sec->Name, ".text", 5) == 0) return {base + sec->VirtualAddress, base + sec->VirtualAddress + sec->Misc.VirtualSize};
        }
        return {};
    }

    auto parse(const char* s) -> std::vector<int>
    {
        std::vector<int> out;
        while (*s)
        {
            if (*s == ' ') { ++s; continue; }
            if (s[0] == '?') { out.push_back(-1); s += (s[1] == '?') ? 2 : 1; continue; }
            out.push_back(static_cast<int>(strtoul(std::string(s, 2).c_str(), nullptr, 16)));
            s += 2;
        }
        return out;
    }

    auto find_all(const Text& t, const Pattern& p, size_t limit = 2) -> std::vector<uint8_t*>
    {
        std::vector<uint8_t*> hits;
        auto pat = parse(p.bytes);
        if (pat.empty() || !t.begin) return hits;
        const size_t n = pat.size();
        for (uint8_t* cur = t.begin; cur + n <= t.end; ++cur)
        {
            if (pat[0] >= 0 && *cur != pat[0]) continue;
            size_t k = 1;
            for (; k < n; ++k)
            {
                if (pat[k] >= 0 && cur[k] != pat[k]) break;
            }
            if (k == n)
            {
                hits.push_back(cur);
                if (hits.size() >= limit) break;
            }
        }
        return hits;
    }

    // ---------------------------------------------------------------- state

    std::vector<std::unique_ptr<PLH::x64Detour>> g_detours;
    uint64_t t_remap{}, t_hover{};
    uint64_t g_n_hover{};
    std::vector<uint64_t*> g_patched;   // vtable slots pointing at our remap hook (t_remap: what they held)
    bool g_ready{};
    std::string g_status{"not started"};

    LuaMadeSimple::Lua* g_lua{};   // the WeatherControl Lua mod, while it runs
    bool g_in_lua{};

    uintptr_t g_selected{};        // the menu item the highlight is on (0: none)
    uint64_t g_n_remap{}, g_n_known{};                 // counters, for testing (WCN_Stats)
    std::string g_last_keys;                           // the last few key names seen, for testing

    // The keys we handle: FName comparison indexes, looked up once the names exist.
    struct Key
    {
        const wchar_t* name;
        int code;
        uint32_t index{};
        bool held{};               // a press of it was ours: its repeats and release are ours too
    };
    std::array<Key, 10> g_keys{{
            {STR("Gamepad_DPad_Up"), 1},
            {STR("Gamepad_DPad_Down"), 2},
            {STR("Gamepad_DPad_Left"), 3},
            {STR("Gamepad_DPad_Right"), 4},
            {STR("Gamepad_LeftStick_Up"), 1},
            {STR("Gamepad_LeftStick_Down"), 2},
            {STR("Gamepad_LeftStick_Left"), 3},
            {STR("Gamepad_LeftStick_Right"), 4},
            {STR("Gamepad_FaceButton_Bottom"), 5},
            {STR("Gamepad_FaceButton_Right"), 6},
    }};
    bool g_keys_known{};

    auto look_up_keys() -> bool
    {
        if (g_keys_known) return true;
        bool all = true;
        for (auto& k : g_keys)
        {
            if (!k.index) k.index = Unreal::FName(k.name, Unreal::FNAME_Find).GetComparisonIndex().ToUnstableInt();
            if (!k.index) all = false;
        }
        g_keys_known = all;
        return all;
    }

    // Ask the Lua side whether a key press is ours.
    auto ask_lua(int code, uintptr_t item) -> bool
    {
        if (!g_lua || g_in_lua) return false;
        g_in_lua = true;
        bool ours = false;
        try
        {
            g_lua->prepare_function_call("WC_PadKey");
            g_lua->set_integer(code);
            g_lua->set_integer(static_cast<int64_t>(item));
            g_lua->call_function(2, 1);
            // get_bool also pops the value; anything else is popped by hand
            if (g_lua->is_bool(-1)) ours = g_lua->get_bool(-1);
            else g_lua->discard_value(-1);
        }
        catch (...)
        {
            ours = false;
        }
        g_in_lua = false;
        return ours;
    }

    // ---------------------------------------------------------------- mouse

    HHOOK g_mouse_hook{};
    bool g_pad_active{};
    POINT g_pad_point{};
    constexpr LONG MOUSE_SLACK = 3;   // pixels: a hand on the desk shouldn't count

    auto CALLBACK mouse_proc(int code, WPARAM msg, LPARAM lp) -> LRESULT
    {
        if (code == HC_ACTION && g_pad_active && g_lua && !g_in_lua)
        {
            auto m = reinterpret_cast<MOUSEHOOKSTRUCT*>(lp);
            bool moved = (msg == WM_MOUSEMOVE || msg == WM_NCMOUSEMOVE) &&
                         (std::abs(m->pt.x - g_pad_point.x) > MOUSE_SLACK || std::abs(m->pt.y - g_pad_point.y) > MOUSE_SLACK);
            bool clicked = msg == WM_LBUTTONDOWN || msg == WM_RBUTTONDOWN || msg == WM_MBUTTONDOWN || msg == WM_MOUSEWHEEL;
            if (moved || clicked)
            {
                g_pad_active = false;
                g_in_lua = true;
                try
                {
                    g_lua->call_function("WC_PadMouse", 0, 0);
                }
                catch (...) {}
                g_in_lua = false;
            }
        }
        return CallNextHookEx(g_mouse_hook, code, msg, lp);
    }

    // The game window's thread (it pumps the window's messages: the game thread).
    auto game_window_thread() -> DWORD
    {
        struct Find { DWORD pid; DWORD tid; } f{GetCurrentProcessId(), 0};
        EnumWindows(
                [](HWND w, LPARAM lp) -> BOOL {
                    auto f = reinterpret_cast<Find*>(lp);
                    DWORD pid{};
                    DWORD tid = GetWindowThreadProcessId(w, &pid);
                    wchar_t cls[64]{};
                    GetClassNameW(w, cls, 64);
                    if (pid == f->pid && wcscmp(cls, L"UnrealWindow") == 0 && IsWindowVisible(w))
                    {
                        f->tid = tid;
                        return FALSE;
                    }
                    return TRUE;
                },
                reinterpret_cast<LPARAM>(&f));
        return f.tid;
    }

    auto set_pad_active(bool on) -> void
    {
        g_pad_active = on;
        if (!on) return;
        GetCursorPos(&g_pad_point);
        if (!g_mouse_hook)
        {
            if (DWORD tid = game_window_thread()) g_mouse_hook = SetWindowsHookExW(WH_MOUSE, &mouse_proc, nullptr, tid);
        }
    }

    // ---------------------------------------------------------------- ticking one actor

    // AActor::PrimaryActorTick (an FActorTickFunction) sits at +0x28; FTickFunction's virtuals are
    // [0] destructor, [1] ExecuteTick(float DeltaTime, ELevelTick, ENamedThreads::Type, const FGraphEventRef&).
    constexpr size_t ACTOR_TICK_FUNCTION = 0x28;
    using ExecuteTickFn = void (*)(void* self, float dt, int tick_type, int thread, void* const* completion);

    auto in_image(uintptr_t p) -> bool
    {
        static uintptr_t lo = 0, hi = 0;
        if (!lo)
        {
            auto base = reinterpret_cast<uintptr_t>(GetModuleHandleW(nullptr));
            auto nt = reinterpret_cast<IMAGE_NT_HEADERS*>(base + reinterpret_cast<IMAGE_DOS_HEADER*>(base)->e_lfanew);
            lo = base;
            hi = base + nt->OptionalHeader.SizeOfImage;
        }
        return p >= lo && p < hi;
    }

    // Kept apart (no C++ objects) so a fault in the game's tick is caught rather than ending the game.
    auto seh_exec(ExecuteTickFn exec, void* tf, float dt, int n) -> bool
    {
        __try
        {
            void* no_event = nullptr;
            constexpr int LEVELTICK_ALL = 2, GAME_THREAD = 2;
            for (int i = 0; i < n; ++i) exec(tf, dt, LEVELTICK_ALL, GAME_THREAD, &no_event);
            return true;
        }
        __except (EXCEPTION_EXECUTE_HANDLER)
        {
            return false;
        }
    }

    auto tick_actor(uintptr_t actor, float dt, int n) -> std::string
    {
        if (!actor) return "no actor";
        auto tf = reinterpret_cast<void*>(actor + ACTOR_TICK_FUNCTION);
        auto vt = *reinterpret_cast<uintptr_t*>(tf);
        if (!in_image(vt)) return "tick function not found";
        auto exec = reinterpret_cast<ExecuteTickFn*>(vt)[1];
        if (!in_image(reinterpret_cast<uintptr_t>(exec))) return "tick function not found";
        return seh_exec(exec, tf, dt, n) ? "ok" : "the tick faulted";
    }

    // ---------------------------------------------------------------- hooks

    auto hk_hover(uintptr_t item, bool hovered) -> void
    {
        ++g_n_hover;
        if (hovered) g_selected = item;
        else if (g_selected == item) g_selected = 0;
        reinterpret_cast<void (*)(uintptr_t, bool)>(t_hover)(item, hovered);
    }

    // FInputKeyEventArgs: FKey at +0x10 (its FName first: comparison index, number), EInputEvent at +0x28
    // (0 pressed, 1 released, 2 repeat).
    constexpr size_t KEY_NAME = 0x10, EVENT = 0x28;

    auto hk_remap(uintptr_t self, uint8_t* args) -> void
    {
        reinterpret_cast<void (*)(uintptr_t, uint8_t*)>(t_remap)(self, args);
        ++g_n_remap;
        auto name = reinterpret_cast<uint32_t*>(args + KEY_NAME);
        if (args[EVENT] == 0 && g_last_keys.size() < 400)
        {
            try
            {
                Unreal::FName n{};
                std::memcpy(&n, name, sizeof(uint32_t) * 2);
                auto w = n.ToString();
                g_last_keys += std::string(w.begin(), w.end()) + " ";
            }
            catch (...) {}
        }
        if (!g_lua || !look_up_keys()) return;
        Key* key = nullptr;
        for (auto& k : g_keys)
        {
            if (k.index == name[0] && name[1] == 0) { key = &k; break; }
        }
        if (!key) return;
        ++g_n_known;
        uint8_t event = args[EVENT];
        bool ours = false;
        if (event == 0)
        {
            key->held = ask_lua(key->code, g_selected);
            ours = key->held;
        }
        else if (key->held)
        {
            ours = true;
            if (event == 1) key->held = false;
            else if (key->code <= 4) ask_lua(key->code, g_selected);   // a held direction repeats
        }
        // ours: make it a key nothing is bound to (NAME_None), so the menu doesn't act on it as well
        if (ours)
        {
            name[0] = 0;
            name[1] = 0;
        }
    }

    // Point every vtable slot in the game's read-only data that holds `fn` at `hook`. Returns how many.
    auto patch_vtables(uint8_t* fn, void* hook) -> int
    {
        auto base = reinterpret_cast<uint8_t*>(GetModuleHandleW(nullptr));
        auto nt = reinterpret_cast<IMAGE_NT_HEADERS64*>(base + reinterpret_cast<IMAGE_DOS_HEADER*>(base)->e_lfanew);
        auto sec = IMAGE_FIRST_SECTION(nt);
        int n = 0;
        for (WORD i = 0; i < nt->FileHeader.NumberOfSections; ++i, ++sec)
        {
            if (memcmp(sec->Name, ".rdata", 6) != 0) continue;
            auto p = reinterpret_cast<uint64_t*>(base + sec->VirtualAddress);
            auto e = reinterpret_cast<uint64_t*>(base + sec->VirtualAddress + sec->Misc.VirtualSize);
            for (; p < e; ++p)
            {
                if (*p != reinterpret_cast<uint64_t>(fn)) continue;
                DWORD old{};
                if (!VirtualProtect(p, sizeof(*p), PAGE_READWRITE, &old)) continue;
                *p = reinterpret_cast<uint64_t>(hook);
                VirtualProtect(p, sizeof(*p), old, &old);
                g_patched.push_back(p);
                ++n;
            }
        }
        return n;
    }

    auto detour(uint8_t* target, void* hook, uint64_t* tramp) -> bool
    {
        auto d = std::make_unique<PLH::x64Detour>(reinterpret_cast<uint64_t>(target), reinterpret_cast<uint64_t>(hook), tramp);
        if (!d->hook()) return false;
        g_detours.push_back(std::move(d));
        return true;
    }

    auto setup() -> void
    {
        Text t = main_text();
        std::string missing;
        auto one = [&](const Pattern& p) -> uint8_t* {
            auto hits = find_all(t, p);
            if (hits.size() != 1)
            {
                missing += std::string(missing.empty() ? "" : ", ") + p.name + (hits.empty() ? " (no match)" : " (several matches)");
                return nullptr;
            }
            return hits[0];
        };
        auto remap = one(P_Remap);
        auto hover = one(P_ItemHover);
        if (!remap || !hover)
        {
            g_status = "not found: " + missing;
            return;
        }
        remap -= REMAP_PATTERN_OFFSET;
        t_remap = reinterpret_cast<uint64_t>(remap);
        if (!detour(hover, reinterpret_cast<void*>(&hk_hover), &t_hover))
        {
            for (auto& d : g_detours) d->unHook();
            g_detours.clear();
            g_status = "could not hook the menu";
            return;
        }
        int slots = patch_vtables(remap, reinterpret_cast<void*>(&hk_remap));
        if (slots == 0)
        {
            for (auto& d : g_detours) d->unHook();
            g_detours.clear();
            g_status = "no vtable holds RemapControllerInput";
            return;
        }
        g_ready = true;
        g_status = "ready (controller keys through " + std::to_string(slots) + " vtables)";
    }
} // namespace

class WeatherControlNative : public CppUserModBase
{
  public:
    WeatherControlNative() : CppUserModBase()
    {
        ModName = STR("WeatherControl");
        ModVersion = STR("1.0");
        ModDescription = STR("Controller support for the WeatherControl panel in the ESC menu");
        ModAuthors = STR("WeatherControl");
        setup();
        Output::send<LogLevel::Normal>(STR("[WeatherControl native] {}\n"), std::wstring(g_status.begin(), g_status.end()));
    }

    ~WeatherControlNative() override
    {
        for (auto& d : g_detours) d->unHook();
        g_detours.clear();
        for (auto p : g_patched)
        {
            DWORD old{};
            if (VirtualProtect(p, sizeof(*p), PAGE_READWRITE, &old))
            {
                *p = t_remap;
                VirtualProtect(p, sizeof(*p), old, &old);
            }
        }
        g_patched.clear();
        if (g_mouse_hook) UnhookWindowsHookEx(g_mouse_hook);
        g_mouse_hook = nullptr;
    }

    auto on_lua_stop(StringViewType mod_name, LuaMadeSimple::Lua&, LuaMadeSimple::Lua&, LuaMadeSimple::Lua&,
                     LuaMadeSimple::Lua*) -> void override
    {
        if (mod_name == STR("WeatherControl"))
        {
            g_lua = nullptr;
            g_pad_active = false;
            for (auto& k : g_keys) k.held = false;
        }
    }

    auto on_lua_start(StringViewType mod_name, LuaMadeSimple::Lua& lua, LuaMadeSimple::Lua& main_lua, LuaMadeSimple::Lua&,
                      LuaMadeSimple::Lua* hook_lua) -> void override
    {
        if (mod_name != STR("WeatherControl")) return;
        g_lua = hook_lua ? hook_lua : &main_lua;   // hook callbacks run on the game thread, as ours do
        lua.register_function("WCN_Ready", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_bool(g_ready);
            return 1;
        });
        lua.register_function("WCN_Stats", [](const LuaMadeSimple::Lua& l) -> int {
            std::string keys_known = g_keys_known ? "yes" : "no";
            l.set_string("remap " + std::to_string(g_n_remap) + ", our keys " + std::to_string(g_n_known) + ", item hovers " + std::to_string(g_n_hover) + ", key names known " + keys_known + ", last pressed: " + g_last_keys);
            g_last_keys.clear();
            return 1;
        });
        lua.register_function("WCN_TickActor", [](const LuaMadeSimple::Lua& l) -> int {
            auto actor = static_cast<uintptr_t>(l.get_integer());
            auto dt = static_cast<float>(l.get_number());
            auto n = static_cast<int>(l.get_integer());
            if (n < 1) n = 1;
            if (n > 600) n = 600;
            l.set_string(tick_actor(actor, dt, n));
            return 1;
        });
        lua.register_function("WCN_PadActive", [](const LuaMadeSimple::Lua& l) -> int {
            set_pad_active(l.is_bool() ? l.get_bool() : false);
            return 0;
        });
        lua.register_function("WCN_Status", [](const LuaMadeSimple::Lua& l) -> int {
            l.set_string(g_status);
            return 1;
        });
    }
};

#define WEATHERCONTROL_API __declspec(dllexport)
extern "C"
{
    WEATHERCONTROL_API CppUserModBase* start_mod() { return new WeatherControlNative(); }
    WEATHERCONTROL_API void uninstall_mod(CppUserModBase* mod) { delete mod; }
}
