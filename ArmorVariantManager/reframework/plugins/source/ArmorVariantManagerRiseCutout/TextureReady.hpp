#pragma once

struct lua_State;

// Call from a REFramework game-thread callback, while the caller owns its
// generated texture. Returns (ready, "ready" | "pending" | "unavailable", reason?).
int ready_texture(lua_State* state);
int ready_material(lua_State* state);
int ready_mesh(lua_State* state);
