// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include "fygui_export.h"
#include <core/playlist/playlist.h>
#include <vector>

namespace Fooyin::SideEffects {
// Playlist indexes that will play after the current one, in order. Empty when the order can't be known in advance.
FYGUI_EXPORT std::vector<int> upcomingIndexes(Playlist* playlist, Playlist::PlayModes mode, int limit);
// False for modes that choose each track at random or repeat the current one.
FYGUI_EXPORT bool hasPredictableOrder(Playlist::PlayModes mode);
} // namespace Fooyin::SideEffects
