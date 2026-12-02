import Foundation
import MediaPlayer
import UIKit

/// Hands playback over to a music app when you tap 5 times.
enum MusicHandoff {
    /// Starts the Music app playing. Works from the background (screen locked).
    /// Uses the chosen playlist if one was picked; otherwise resumes whatever Music was last playing.
    static func playAppleMusic(playlistID: String?, shuffle: Bool) {
        let player = MPMusicPlayerController.systemMusicPlayer
        if MPMediaLibrary.authorizationStatus() == .authorized {
            if let idString = playlistID, let id = UInt64(idString) {
                let query = MPMediaQuery.playlists()
                query.addFilterPredicate(MPMediaPropertyPredicate(
                    value: NSNumber(value: id), forProperty: MPMediaPlaylistPropertyPersistentID))
                if let playlist = query.collections?.first, !playlist.items.isEmpty {
                    player.setQueue(with: playlist)
                }
            } else if player.nowPlayingItem == nil {
                // Nothing queued in Music yet: fall back to the whole library.
                player.setQueue(with: MPMediaQuery.songs())
            }
        }
        player.shuffleMode = shuffle ? .songs : .off
        player.play()
    }

    /// Spotify can't be started from another app in the background. When Readout
    /// gives up audio, iOS tells the app it interrupted (often Spotify) that it may
    /// resume. If Readout is on screen, it also opens Spotify.
    static func resumeSpotify() {
        MainActor.assumeIsolated {
            guard UIApplication.shared.applicationState == .active,
                  let url = URL(string: "spotify:") else { return }
            UIApplication.shared.open(url)
        }
    }

    struct Playlist: Identifiable, Hashable {
        let id: String
        let name: String
        let count: Int
    }

    static func requestAccess() async -> MPMediaLibraryAuthorizationStatus {
        let status = MPMediaLibrary.authorizationStatus()
        guard status == .notDetermined else { return status }
        return await withCheckedContinuation { cont in
            MPMediaLibrary.requestAuthorization { cont.resume(returning: $0) }
        }
    }

    static func playlists() -> [Playlist] {
        let collections = MPMediaQuery.playlists().collections ?? []
        return collections.compactMap { c in
            guard let p = c as? MPMediaPlaylist else { return nil }
            return Playlist(id: String(p.persistentID), name: p.name ?? "Untitled playlist", count: p.count)
        }
    }
}
