import Foundation

/// Pure decision logic for smart shuffle and same-album gapless
/// hand-overs. Kept free of player state so the rules are testable
/// without a player, a network, or a clock; `PlayerService` (iOS)
/// owns the side effects (fetching, inserting, preparing a deck).
enum SmartShufflePlanner {
    /// Queue songs between two inserted recommendations: after this
    /// many queue songs have started, one similar song is inserted
    /// right after the current one, so the pattern the listener hears
    /// is three queue songs, one recommendation, three queue songs…
    static let queueSongsPerInsert = 3

    /// Whether a recommendation is due now. A queue with nothing
    /// after the current song never grows this way — extending a
    /// finished queue is similar-autoplay's job, not smart shuffle's.
    static func insertDue(queueSongsSinceInsert: Int, hasUpcomingQueueSong: Bool) -> Bool {
        hasUpcomingQueueSong && queueSongsSinceInsert >= queueSongsPerInsert
    }

    /// The first candidate that may be inserted: not the seed, not
    /// already in the queue (or queued to play next), and not on the
    /// listener's block list. Candidate order is the similar-songs
    /// endpoint's relevance order and is preserved.
    static func pick(candidates: [Track], seedID: Int, knownIDs: Set<Int>,
                     isBlocked: (Track) -> Bool) -> Track? {
        candidates.first { candidate in
            candidate.id != seedID
                && !knownIDs.contains(candidate.id)
                && !isBlocked(candidate)
        }
    }
}

/// Same-album gapless: when the next queue step is the next track of
/// the same album in listed order, the spare deck is prepared ahead
/// of time and promoted the moment the current item ends, so the
/// seam has no resolve gap. Every other step advances normally.
enum AlbumGaplessPlanner {
    /// Whether `current` and `next` are adjacent tracks of one album.
    /// Album identity is the album id when both tracks carry one;
    /// platforms whose tracks carry no album id (QQ search tracks,
    /// local imports) fall back to album name + a shared artist name,
    /// so two different artists' same-named albums never match. When
    /// both tracks carry a track number on the same disc, the numbers
    /// must also be consecutive — a playlist holding track 1 and
    /// track 3 of an album back to back is not an album seam.
    static func isSameAlbumAdjacent(_ current: Track, _ next: Track) -> Bool {
        guard current.id != next.id else { return false }
        let sameAlbum: Bool
        if current.album.id != 0, next.album.id != 0 {
            sameAlbum = current.album.id == next.album.id
                && current.provider == next.provider
        } else {
            let currentName = BlockedContentStore.normalized(current.album.name)
            let nextName = BlockedContentStore.normalized(next.album.name)
            let currentArtists = Set(current.artists.map { BlockedContentStore.normalized($0.name) })
            let nextArtists = Set(next.artists.map { BlockedContentStore.normalized($0.name) })
            sameAlbum = !currentName.isEmpty
                && currentName == nextName
                && current.provider == next.provider
                && !currentArtists.intersection(nextArtists).isEmpty
        }
        guard sameAlbum else { return false }
        if current.trackNo > 0, next.trackNo > 0,
           (current.disc ?? "") == (next.disc ?? "") {
            return next.trackNo == current.trackNo + 1
        }
        return true
    }

    /// Whether a gapless hand-over may be armed for this pair.
    ///
    /// Priority against AutoMix is explicit: AutoMix wins. While
    /// AutoMix is on, its planner owns every seam (including a
    /// same-album one, where it may still crossfade), and gapless
    /// never arms — the two never fight over the spare deck. Turning
    /// AutoMix off hands same-album seams back to gapless.
    ///
    /// Shuffle, a play-next item, repeat-one, FM, the offline queue,
    /// a liked-roam wrap and 心动模式 all decide the next song
    /// elsewhere, so none of them arms a gapless hand-over either.
    static func isEligible(current: Track, next: Track,
                           gaplessEnabled: Bool, autoMixEnabled: Bool,
                           shuffleEnabled: Bool, repeatOne: Bool,
                           hasPlayNext: Bool, isFM: Bool, usesOfflineQueue: Bool,
                           isLikedRoam: Bool, isHeartbeat: Bool) -> Bool {
        gaplessEnabled
            && !autoMixEnabled
            && !shuffleEnabled
            && !repeatOne
            && !hasPlayNext
            && !isFM
            && !usesOfflineQueue
            && !isLikedRoam
            && !isHeartbeat
            && isSameAlbumAdjacent(current, next)
    }
}
