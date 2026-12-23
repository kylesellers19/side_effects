// SPDX-License-Identifier: GPL-3.0-or-later
#include "upnext.h"
#include <set>

namespace Fooyin::SideEffects {
bool hasPredictableOrder(Playlist::PlayModes mode)
{
    if(mode & Playlist::RepeatTrack)
        return false;
    if(mode & Playlist::ShuffleTracks)
        return !(mode & Playlist::RepeatAlbum);
    return (mode & Playlist::ShuffleAlbums) || !(mode & Playlist::Random);
}

std::vector<int> upcomingIndexes(Playlist* playlist, Playlist::PlayModes mode, int limit)
{
    std::vector<int> result;
    if(!playlist || playlist->currentTrackIndex() < 0 || !hasPredictableOrder(mode))
        return result;
    std::set<int> seen{playlist->currentTrackIndex()};
    // Step one track at a time so repeat modes wrap around instead of restarting at the first track.
    int index = playlist->currentTrackIndex();
    while(static_cast<int>(result.size()) < limit) {
        index = playlist->nextIndexFrom(index, 1, mode);
        if(index < 0 || !seen.insert(index).second)
            break;
        result.push_back(index);
    }
    return result;
}
} // namespace Fooyin::SideEffects
