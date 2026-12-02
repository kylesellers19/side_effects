// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#include "fygui_export.h"
#include <array>
#include <core/track.h>

namespace Fooyin::SideEffects {
using FacetSelection = std::array<QStringList, 3>;
struct FYGUI_EXPORT LibraryResult
{
    TrackList tracks;
    std::array<QStringList, 3> choices;
};
// OR within a facet; AND between facets. Empty selection means All.
FYGUI_EXPORT LibraryResult queryLibrary(const TrackList& source, const QString& search, const FacetSelection& selected,
                                        const QString& collection);
} // namespace Fooyin::SideEffects
