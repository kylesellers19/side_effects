// SPDX-License-Identifier: GPL-3.0-or-later
#include "libraryquery.h"
#include <QSet>
#include <algorithm>
#include <core/scripting/trackqueryfilter.h>

using namespace Qt::StringLiterals;

namespace Fooyin::SideEffects {
LibraryResult queryLibrary(const TrackList& source, const QString& search, const FacetSelection& selected,
                           const QString& collection)
{
    TrackList base;
    for(const auto& track : source) {
        if(collection != u"favorites"_s || track.isLoved())
            base.push_back(track);
    }
    if(!search.trimmed().isEmpty()) {
        TrackQueryFilter filter;
        base = filter.filter(search, base);
    }
    LibraryResult result;
    std::array<QSet<QString>, 3> choices;
    for(const auto& track : base) {
        std::array<QStringList, 3> values{track.genres(), track.artists(), {track.album()}};
        std::array<bool, 3> matches;
        for(size_t i = 0; i < 3; ++i) {
            values[i].removeAll(QString{});
            if(values[i].isEmpty())
                values[i].append(QString{});
            matches[i] = selected[i].isEmpty() || std::ranges::any_of(values[i], [&selected, i](const auto& value) {
                             return selected[i].contains(value);
                         });
        }
        for(size_t i = 0; i < 3; ++i) {
            if(matches[(i + 1) % 3] && matches[(i + 2) % 3])
                for(const auto& value : values[i])
                    choices[i].insert(value);
        }
        if(matches[0] && matches[1] && matches[2])
            result.tracks.push_back(track);
    }
    for(size_t i = 0; i < 3; ++i) {
        // Keep selected values visible even when the current combination has no matches.
        for(const auto& value : selected[i])
            choices[i].insert(value);
        result.choices[i] = choices[i].values();
        result.choices[i].sort(Qt::CaseInsensitive);
    }
    if(collection == u"recent"_s)
        std::stable_sort(result.tracks.begin(), result.tracks.end(),
                         [](const Track& a, const Track& b) { return a.addedTime() > b.addedTime(); });
    return result;
}
} // namespace Fooyin::SideEffects
