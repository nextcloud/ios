// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Simon St-Michel
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import MediaPlayer
import UIKit

/// Connects the audio viewer to the system "Now Playing" surfaces: Lock Screen,
/// Control Center, Dynamic Island, headphone/car buttons and AirPlay receivers.
///
/// iOS shows these controls only when the app does both of the following:
/// 1. publishes a description of the current item in `MPNowPlayingInfoCenter`;
/// 2. registers at least one handler in `MPRemoteCommandCenter`.
///
/// The viewer can keep several `NCAudioViewerModel` instances alive at once
/// (one per audio page), but only the model that started playing *owns* the
/// Now Playing session. Calls from any other model are ignored, so preparing or
/// stopping a neighboring page never clears the controls of the playing one.
@MainActor
final class NCAudioNowPlayingController {
    static let shared = NCAudioNowPlayingController()

    /// Matches the −10/+10 buttons of the in-app audio controls.
    nonisolated static let skipInterval: Double = 10

    /// Longest artwork side, in pixels. The Lock Screen never shows it larger.
    nonisolated private static let artworkMaxPixelSize: CGFloat = 1024

    private weak var owner: NCAudioViewerModel?
    private var commandTargets: [(command: MPRemoteCommand, target: Any)] = []

    // The published dictionary is split so that frequent playback updates
    // (seek, play, pause) never rebuild the title or the artwork.
    private var metadataInfo: [String: Any] = [:]
    private var playbackInfo: [String: Any] = [:]
    private var artwork: MPMediaItemArtwork?
    private var artworkData: Data?
    private var artworkTask: Task<Void, Never>?

    private init() { }

    // MARK: - Session ownership

    /// Makes `model` the owner of the Now Playing session and enables the remote commands.
    func activate(_ model: NCAudioViewerModel, metadata: NCAudioNowPlayingMetadata) {
        // Without an owner every other method of this class does nothing.
        guard !NCBrandOptions.shared.disable_external_playback else {
            return
        }

        if owner !== model {
            owner = model
            clearPublishedState()
        }

        registerRemoteCommandsIfNeeded()
        updateMetadata(model, metadata: metadata)
    }

    /// Publishes the title, artist, album and artwork. Ignored unless `model` owns the session.
    /// The artwork is decoded off the main thread, once per image.
    func updateMetadata(_ model: NCAudioViewerModel, metadata: NCAudioNowPlayingMetadata) {
        guard owner === model else {
            return
        }

        metadataInfo = Self.metadataInfo(for: metadata)

        if metadata.artworkData != artworkData {
            artworkData = metadata.artworkData
            artworkTask?.cancel()
            artworkTask = nil

            // The previous artwork stays until the new one is decoded, so the Lock Screen never shows none.
            if metadata.artworkData == nil {
                artwork = nil
            }

            if let data = metadata.artworkData {
                artworkTask = Task { [weak self] in
                    let image = await Self.decodeArtwork(data)
                    guard !Task.isCancelled, let self, self.artworkData == data else {
                        return
                    }

                    self.artwork = image.map(Self.artwork(from:))
                    self.publish()
                }
            }
        }

        publish()
    }

    /// Publishes the position, duration and play/pause state. Ignored unless `model` owns the session.
    func updatePlayback(_ model: NCAudioViewerModel, duration: Double, elapsedTime: Double, isPlaying: Bool) {
        guard owner === model else {
            return
        }

        playbackInfo = Self.playbackInfo(duration: duration, elapsedTime: elapsedTime, isPlaying: isPlaying)
        publish()
    }

    /// Removes the Lock Screen and Control Center controls. Ignored unless `model` owns the session.
    func deactivate(_ model: NCAudioViewerModel) {
        guard owner === model else {
            return
        }

        owner = nil
        unregisterRemoteCommands()
        clearPublishedState()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Now Playing info

    /// The part of the Now Playing dictionary that describes the item (artwork excluded).
    nonisolated static func metadataInfo(for metadata: NCAudioNowPlayingMetadata) -> [String: Any] {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: metadata.title,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue
        ]

        if let artist = metadata.artist {
            info[MPMediaItemPropertyArtist] = artist
        }

        if let albumTitle = metadata.albumTitle {
            info[MPMediaItemPropertyAlbumTitle] = albumTitle
        }

        return info
    }

    /// The part of the Now Playing dictionary that describes playback.
    ///
    /// The system advances the displayed position on its own from the elapsed time
    /// and the playback rate, so this only needs to be published when the state
    /// changes (play, pause, seek, new duration), not on every tick.
    nonisolated static func playbackInfo(duration: Double, elapsedTime: Double, isPlaying: Bool) -> [String: Any] {
        var info: [String: Any] = [
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsedTime.isFinite ? max(0, elapsedTime) : 0.0,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0
        ]

        if duration.isFinite, duration > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }

        return info
    }

    private func publish() {
        var info = metadataInfo.merging(playbackInfo) { _, playback in playback }

        if let artwork {
            info[MPMediaItemPropertyArtwork] = artwork
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func clearPublishedState() {
        artworkTask?.cancel()
        artworkTask = nil
        artwork = nil
        artworkData = nil
        metadataInfo = [:]
        playbackInfo = [:]
    }

    /// Decodes and downsizes embedded cover art, which can be several megabytes.
    /// `@concurrent` runs it off the main thread.
    @concurrent
    nonisolated private static func decodeArtwork(_ data: Data) async -> UIImage? {
        guard let image = UIImage(data: data) else {
            return nil
        }

        let longestSide = max(image.size.width, image.size.height)
        guard longestSide > artworkMaxPixelSize else {
            return image.preparingForDisplay() ?? image
        }

        let scale = artworkMaxPixelSize / longestSide
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return image.preparingThumbnail(of: size) ?? image
    }

    /// `nonisolated` on purpose: the system calls the artwork request handler on a
    /// background queue. A closure created inside a `@MainActor` method would be
    /// main-actor isolated and trap under Swift 6 when called from that queue.
    nonisolated private static func artwork(from image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    // MARK: - Remote commands

    private func registerRemoteCommandsIfNeeded() {
        guard commandTargets.isEmpty else {
            return
        }

        let center = MPRemoteCommandCenter.shared()

        addTarget(center.playCommand) { $0.play() }
        addTarget(center.pauseCommand) { $0.pause() }
        // Sent by wired/Bluetooth headphones and some car systems.
        addTarget(center.togglePlayPauseCommand) { $0.togglePlayback() }

        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: Self.skipInterval)]
        addTarget(center.skipBackwardCommand, reading: { ($0 as? MPSkipIntervalCommandEvent)?.interval ?? Self.skipInterval }) { model, interval in
            model.seek(to: model.currentTime - interval)
        }

        center.skipForwardCommand.preferredIntervals = [NSNumber(value: Self.skipInterval)]
        addTarget(center.skipForwardCommand, reading: { ($0 as? MPSkipIntervalCommandEvent)?.interval ?? Self.skipInterval }) { model, interval in
            model.seek(to: model.currentTime + interval)
        }

        // Dragging the progress bar on the Lock Screen or in Control Center.
        addTarget(center.changePlaybackPositionCommand, reading: { ($0 as? MPChangePlaybackPositionCommandEvent)?.positionTime }) { model, position in
            model.seek(to: position)
        }
    }

    private func addTarget(_ command: MPRemoteCommand, action: @escaping @MainActor (NCAudioViewerModel) -> Void) {
        addTarget(command, reading: { _ in () }, action: { model, _ in action(model) })
    }

    /// `reading` extracts the event's value on the calling thread; `action` then runs on the main actor.
    private func addTarget<Value: Sendable>(
        _ command: MPRemoteCommand,
        reading value: @escaping @Sendable (MPRemoteCommandEvent) -> Value?,
        action: @escaping @MainActor (NCAudioViewerModel, Value) -> Void
    ) {
        command.isEnabled = true
        let target = command.addTarget(handler: Self.makeHandler(for: self, reading: value, action: action))
        commandTargets.append((command, target))
    }

    /// `nonisolated` for the same reason as `artwork(from:)`: MediaPlayer does not
    /// guarantee which thread calls the handler, so it must not be main-actor isolated.
    nonisolated private static func makeHandler<Value: Sendable>(
        for controller: NCAudioNowPlayingController,
        reading value: @escaping @Sendable (MPRemoteCommandEvent) -> Value?,
        action: @escaping @MainActor (NCAudioViewerModel, Value) -> Void
    ) -> @Sendable (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        { [weak controller] event in
            guard let value = value(event) else {
                return .commandFailed
            }

            Task { @MainActor in
                guard let model = controller?.owner else {
                    return
                }

                action(model, value)
            }

            return .success
        }
    }

    /// Removing the handlers is enough: a command without handlers is hidden by the system.
    /// `isEnabled` is left untouched because the command center is shared with the video players.
    private func unregisterRemoteCommands() {
        for (command, target) in commandTargets {
            command.removeTarget(target)
        }

        commandTargets.removeAll()
    }
}
